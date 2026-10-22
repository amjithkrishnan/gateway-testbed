#!/usr/bin/env bash
# Phase 7: pull resource and gateway metrics from CloudWatch for every run of a campaign.
#
#   ./collect_metrics.sh <campaign>          (run it 3+ minutes after the last run: CloudWatch
#                                             needs a few minutes to publish the last datapoints)
#
# For each run in ~/results/run-log.csv that belongs to <campaign> it writes
# ~/results/<campaign>/<run_id>.metrics.json with 1-minute datapoints over the *measured* window
# (warm-up / edges removed, whole minutes only) and a summary (mean and max), then uploads to S3.
#
# Sources (all free or already enabled):
#   ECS Container Insights  CpuUtilized / CpuReserved / MemoryUtilized / MemoryReserved
#                           for the backend service and, for kong/scg, the gateway service
#   AWS/ApiGateway          Count, Latency (avg, p99), IntegrationLatency (avg), 4XXError, 5XXError
#                           for apigw runs (API-level metrics, no detailed metrics needed)
set -uo pipefail
CAMPAIGN="${1:?usage: collect_metrics.sh <campaign>}"
REGION="${AWS_REGION:-eu-west-1}"
PREFIX="${PREFIX:-testbed}"
LOG="$HOME/results/run-log.csv"
OUT="$HOME/results/$CAMPAIGN"
[[ -f "$LOG" ]] || { echo "no run log at $LOG" >&2; exit 1; }
mkdir -p "$OUT"

param() { aws ssm get-parameter --region "$REGION" --name "/$PREFIX/$1" --query Parameter.Value --output text; }
CLUSTER="$(param infra/cluster)"
BUCKET="$(param infra/results_bucket)"
API_NAME="$PREFIX-apigw"
STAGE="v1"

# one Container Insights query block per service: id prefix, service name
ci_queries() {  # ci_queries <id-prefix> <service>
  local p="$1" svc="$2"
  for m in CpuUtilized CpuReserved MemoryUtilized MemoryReserved; do
    jq -n --arg id "${p}_$(echo "$m" | tr 'A-Z' 'a-z')" --arg m "$m" --arg c "$CLUSTER" --arg s "$svc" '{
      Id: $id, ReturnData: true,
      MetricStat: { Period: 60, Stat: "Average",
        Metric: { Namespace: "ECS/ContainerInsights", MetricName: $m,
          Dimensions: [ {Name: "ClusterName", Value: $c}, {Name: "ServiceName", Value: $s} ] } } }'
  done
}

apigw_queries() {
  for spec in "Count:Sum" "Latency:Average" "Latency:p99" "IntegrationLatency:Average" "4XXError:Sum" "5XXError:Sum"; do
    local m="${spec%%:*}" st="${spec##*:}"
    jq -n --arg id "apigw_$(echo "${m}_${st}" | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9_')" --arg m "$m" --arg st "$st" \
          --arg api "$API_NAME" --arg stage "$STAGE" '{
      Id: $id, ReturnData: true,
      MetricStat: { Period: 60, Stat: $st,
        Metric: { Namespace: "AWS/ApiGateway", MetricName: $m,
          Dimensions: [ {Name: "ApiName", Value: $api}, {Name: "Stage", Value: $stage} ] } } }'
  done
}

n=0
# columns: run_id,campaign,block,position,target,scenario,"params",start_utc,end_utc,...
while IFS= read -r line; do
  run_id=$(echo "$line" | cut -d, -f1)
  camp=$(echo "$line" | cut -d, -f2)
  [[ "$camp" == "$CAMPAIGN" ]] || continue
  target=$(echo "$line" | cut -d, -f5)
  # params are quoted and may contain spaces but no commas; start/end are the 2 fields after them
  start=$(echo "$line" | awk -F'",' '{print $2}' | cut -d, -f1)
  end=$(echo "$line" | awk -F'",' '{print $2}' | cut -d, -f2)

  scenario=$(echo "$line" | cut -d, -f6)
  params=$(echo "$line" | sed -n 's/^[^"]*"\([^"]*\)".*/\1/p')
  # Measured window = the part of the run that k6 analyses:
  #   s2: after the warm-up (WARMUP, default 60s); s3: without the first/last EDGE_SECONDS (120);
  #   s1: the whole run. Then shrink to whole CloudWatch minutes, so partial minutes and
  #   warm-up spikes do not bias the averages.
  warm=0; tail=0
  case "$scenario" in
    s2) warm=$(echo "$params" | grep -o 'WARMUP=[0-9]*' | cut -d= -f2); warm=${warm:-60} ;;
    s3) warm=$(echo "$params" | grep -o 'EDGE_SECONDS=[0-9]*' | cut -d= -f2); warm=${warm:-120}; tail=$warm ;;
  esac
  ms=$(( $(date -u -d "$start" +%s) + warm ))
  me=$(( $(date -u -d "$end" +%s) - tail ))
  rs=$(( (ms + 59) / 60 * 60 ))            # round start up to the next whole minute
  re=$(( me / 60 * 60 ))                   # round end down
  if (( re - rs < 60 )); then rs=$ms; re=$me; fi   # very short run: keep the raw window
  s=$(date -u -d "@$rs" +%FT%TZ)
  e=$(date -u -d "@$re" +%FT%TZ)

  Q=$( { ci_queries backend "$PREFIX-backend"
         case "$target" in
           kong|scg) ci_queries gateway "$PREFIX-$target" ;;
           apigw)    apigw_queries ;;
         esac; } | jq -s '.')

  RAW=$(aws cloudwatch get-metric-data --region "$REGION" --start-time "$s" --end-time "$e" \
          --metric-data-queries "$Q" --scan-by TimestampAscending --output json) || { echo "  $run_id: query failed"; continue; }

  echo "$RAW" | jq --arg run "$run_id" --arg target "$target" --arg start "$start" --arg end "$end" --arg ms "$s" --arg me "$e" '
    def summary: if (.Values | length) > 0
                 then {mean: ((.Values | add) / (.Values | length)), max: (.Values | max), points: (.Values | length)}
                 else {mean: null, max: null, points: 0} end;
    def by_ts($m): if $m then ([range(0; $m.timestamps | length) as $k | {key: $m.timestamps[$k], value: $m.values[$k]}] | from_entries) else {} end;
    { run_id: $run, target: $target, window: {start: $start, end: $end, measured_start: $ms, measured_end: $me},
      metrics: ([.MetricDataResults[] | {key: .Id,
                 value: ({timestamps: .Timestamps, values: .Values} + summary)}] | from_entries) }
    | .derived = {
        backend_cpu_pct_mean: (if .metrics.backend_cpuutilized.mean and .metrics.backend_cpureserved.mean
                               then 100 * .metrics.backend_cpuutilized.mean / .metrics.backend_cpureserved.mean else null end),
        gateway_cpu_pct_mean: (if .metrics.gateway_cpuutilized.mean and .metrics.gateway_cpureserved.mean
                               then 100 * .metrics.gateway_cpuutilized.mean / .metrics.gateway_cpureserved.mean else null end),
        gateway_cpu_pct_max:  (if .metrics.gateway_cpuutilized.max and .metrics.gateway_cpureserved.mean
                               then 100 * .metrics.gateway_cpuutilized.max / .metrics.gateway_cpureserved.mean else null end),
        gateway_mem_mb_max:   .metrics.gateway_memoryutilized.max,
        # API Gateway only: time spent inside the managed service = Latency - IntegrationLatency,
        # averaged over the measured minutes and weighted by the request count of each minute.
        apigw_overhead_ms_mean: (
          by_ts(.metrics.apigw_count_sum) as $c | by_ts(.metrics.apigw_latency_average) as $l
          | by_ts(.metrics.apigw_integrationlatency_average) as $i
          | [$c | keys[] | select($l[.] != null and $i[.] != null)] as $ks
          | if ($ks | length) == 0 then null
            else ([$ks[] | $c[.] * ($l[.] - $i[.])] | add) / ([$ks[] | $c[.]] | add) end),
        apigw_latency_ms_mean: (
          by_ts(.metrics.apigw_count_sum) as $c | by_ts(.metrics.apigw_latency_average) as $l
          | [$c | keys[] | select($l[.] != null)] as $ks
          | if ($ks | length) == 0 then null
            else ([$ks[] | $c[.] * $l[.]] | add) / ([$ks[] | $c[.]] | add) end)
      }' > "$OUT/${run_id}.metrics.json"

  printf '  %-40s %s\n' "$run_id" "$(jq -c '.derived' "$OUT/${run_id}.metrics.json")"
  n=$((n+1))
done < <(tail -n +2 "$LOG")

echo "Collected metrics for $n run(s) of $CAMPAIGN."
aws s3 cp "$OUT/" "s3://$BUCKET/results/$CAMPAIGN/" --recursive --region "$REGION" --exclude "*" --include "*.metrics.json" --quiet
