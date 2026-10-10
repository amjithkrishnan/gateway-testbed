#!/usr/bin/env bash
# One measurement run on the load generator.
#
#   ./run_one.sh <target> <scenario> [KEY=VALUE ...]
#     target:   baseline | apigw | kong | scg
#     scenario: s1 | s2 | s3
#     KEY=VALUE are passed to k6 as environment (e.g. RATE=200 DURATION=600s, LIMIT=100 VUS=10)
#
# Optional environment:
#   CAMPAIGN  name of the campaign folder        (default: adhoc)
#   BLOCK     block number, POSITION  order in block (written to the run log)
#   RESTART   1 = restart the gateway task before the run (kong/scg; default 1)
#   RESET     1 = reset the backend data store on every backend task (default 1)
#   RAW       1 = also write every sample to a gzipped CSV (large; default 0)
#
# Steps: read target URLs from SSM -> reset backend -> restart gateway -> wait until healthy ->
# get tokens (once) -> k6 run with load-generator CPU logging -> upload to S3 -> append run log.
set -uo pipefail

TARGET="${1:?usage: run_one.sh <baseline|apigw|kong|scg> <s1|s2|s3> [KEY=VALUE ...]}"
SCN="${2:?usage: run_one.sh <target> <s1|s2|s3> [KEY=VALUE ...]}"
shift 2
EXTRA=("$@")

REGION="${AWS_REGION:-eu-west-1}"
PREFIX="${PREFIX:-testbed}"
HERE="$(cd "$(dirname "$0")" && pwd)"
TOOLS="${TOOLS:-$HOME/tools}"
CAMPAIGN="${CAMPAIGN:-adhoc}"
RESTART="${RESTART:-1}"
RESET="${RESET:-1}"
RAW="${RAW:-0}"

case "$SCN" in
  s1) SCRIPT=s1_step.js ;;
  s2) SCRIPT=s2_constant.js ;;
  s3) SCRIPT=s3_ratelimit.js ;;
  *) echo "unknown scenario: $SCN" >&2; exit 2 ;;
esac

param() { aws ssm get-parameter --region "$REGION" --name "/$PREFIX/$1" --query Parameter.Value --output text 2>/dev/null; }

BASE_URL="$(param "targets/$TARGET")"
[[ -n "$BASE_URL" && "$BASE_URL" != "None" ]] || { echo "no URL for target '$TARGET' in SSM /$PREFIX/targets/" >&2; exit 2; }
BUCKET="$(param infra/results_bucket)"
CLUSTER="$(param infra/cluster)"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
RUN_ID="${STAMP}_${TARGET}_${SCN}"
OUT="$HOME/results/$CAMPAIGN"
mkdir -p "$OUT"
LOG="$HOME/results/run-log.csv"
[[ -f "$LOG" ]] || echo "run_id,campaign,block,position,target,scenario,params,start_utc,end_utc,k6_exit,lg_cpu_mean,lg_cpu_max,summary" > "$LOG"

echo "=== $RUN_ID  ($BASE_URL)  ${EXTRA[*]:-}"

# ---- 1. reset the backend data store on every backend task (same starting data for every run)
if [[ "$RESET" == 1 ]]; then
  TASKS=$(aws ecs list-tasks --region "$REGION" --cluster "$CLUSTER" --service-name "$PREFIX-backend" --query 'taskArns' --output text)
  IPS=$(aws ecs describe-tasks --region "$REGION" --cluster "$CLUSTER" --tasks $TASKS \
        --query 'tasks[].attachments[].details[?name==`privateIPv4Address`].value[]' --output text)
  for ip in $IPS; do
    curl -s --max-time 5 -o /dev/null -w "  reset $ip -> %{http_code}\n" -X POST "http://$ip:8080/internal/reset"
  done
fi

# ---- 2. restart the gateway task (kong/scg): every run starts from a fresh process
if [[ "$RESTART" == 1 && ( "$TARGET" == kong || "$TARGET" == scg ) ]]; then
  echo "  restarting $PREFIX-$TARGET ..."
  aws ecs update-service --region "$REGION" --cluster "$CLUSTER" --service "$PREFIX-$TARGET" \
      --force-new-deployment --query 'service.serviceName' --output text >/dev/null
  sleep 20
  aws ecs wait services-stable --region "$REGION" --cluster "$CLUSTER" --services "$PREFIX-$TARGET"
  sleep 15   # let the Cloud Map DNS record (TTL 10 s) point at the new task
fi

# ---- 3. wait until the target answers
for i in $(seq 1 40); do
  code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 5 "$BASE_URL/api/ping")
  [[ "$code" == 200 ]] && break
  sleep 3
done
[[ "$code" == 200 ]] || { echo "target not healthy (last status $code)" >&2; exit 3; }

# ---- 4. tokens: one per identity per run (Cognito charges per machine-token request)
TOKEN_READER="$("$TOOLS/get-token.sh" reader)" || { echo "token failed" >&2; exit 4; }
TOKEN_WRITER="$("$TOOLS/get-token.sh" writer)" || { echo "token failed" >&2; exit 4; }

# ---- 5. k6 run, logging load-generator CPU every second
SUMMARY="$OUT/${RUN_ID}.summary.json"
CPU_LOG="$OUT/${RUN_ID}.cpu.log"
K6_ARGS=(run --quiet)
[[ "$RAW" == 1 ]] && K6_ARGS+=(--out "csv=$OUT/${RUN_ID}.samples.csv.gz")
ENV_ARGS=()
for kv in "${EXTRA[@]}"; do ENV_ARGS+=(-e "$kv"); done

ulimit -n 65535 2>/dev/null || true
vmstat -n 1 > "$CPU_LOG" &
VMSTAT_PID=$!
START_UTC="$(date -u +%FT%TZ)"

# GODEBUG=http2client=0 keeps every target on HTTP/1.1 (Kong and SCG only offer HTTP/1.1).
GODEBUG=http2client=0 k6 "${K6_ARGS[@]}" \
  -e TARGET="$TARGET" -e BASE_URL="$BASE_URL" -e RUN_ID="$RUN_ID" -e SUMMARY_FILE="$SUMMARY" \
  -e TOKEN_READER="$TOKEN_READER" -e TOKEN_WRITER="$TOKEN_WRITER" \
  "${ENV_ARGS[@]}" "$HERE/$SCRIPT" | tee "$OUT/${RUN_ID}.k6.txt"
K6_EXIT=${PIPESTATUS[0]}

END_UTC="$(date -u +%FT%TZ)"
kill "$VMSTAT_PID" 2>/dev/null
# vmstat column 15 = idle %. CPU used = 100 - idle (header lines skipped).
read -r CPU_MEAN CPU_MAX < <(awk 'NR>2 {u=100-$15; s+=u; n++; if(u>m)m=u} END {if(n) printf "%.1f %.1f\n", s/n, m; else print "NA NA"}' "$CPU_LOG")
echo "  k6 exit $K6_EXIT | load-generator CPU mean ${CPU_MEAN}% max ${CPU_MAX}%"
[[ "${CPU_MAX%.*}" =~ ^[0-9]+$ ]] && (( ${CPU_MAX%.*} > 70 )) && echo "  WARNING: load generator above 70 % CPU - this run may be limited by the client"

echo "$RUN_ID,$CAMPAIGN,${BLOCK:-},${POSITION:-},$TARGET,$SCN,\"${EXTRA[*]:-}\",$START_UTC,$END_UTC,$K6_EXIT,$CPU_MEAN,$CPU_MAX,$(basename "$SUMMARY")" >> "$LOG"

# ---- 6. upload
aws s3 cp "$OUT/" "s3://$BUCKET/results/$CAMPAIGN/" --recursive --region "$REGION" --exclude "*" --include "${RUN_ID}*" --quiet
aws s3 cp "$LOG" "s3://$BUCKET/results/run-log.csv" --region "$REGION" --quiet
# k6 exit 99 = a threshold failed; in S1 that is the planned early stop, not an error.
exit 0
