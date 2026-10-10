#!/usr/bin/env bash
# A campaign: BLOCKS blocks; in each block every target runs once, in a random order.
#
#   ./run_campaign.sh <s1|s2|s3> <blocks> [KEY=VALUE ...]
#
# Environment:
#   TARGETS   targets to include (default "baseline apigw kong scg"; S3 default "apigw kong scg")
#   LEVELS    S3 only: client concurrency levels, each a separate run (default "1 10 50 100 300")
#   COOLDOWN  seconds between runs (default 60)
#   CAMPAIGN  folder name (default <scenario>_<UTC date-time>)
#   RESTART, RESET, RAW   passed on to run_one.sh
#   COLLECT   1 = collect CloudWatch metrics for every run at the end (default 1)
#
# Examples:
#   ./run_campaign.sh s2 1 RATE=50 DURATION=60s WARMUP=10s                       # Phase 8 check
#   ./run_campaign.sh s1 10 STEP_START=50 STEP_SIZE=50 STEP_MAX=800
#   ./run_campaign.sh s2 10 RATE=240
#   LEVELS="1 10 50" ./run_campaign.sh s3 10 LIMIT=100 DURATION=600s
set -uo pipefail
SCN="${1:?usage: run_campaign.sh <s1|s2|s3> <blocks> [KEY=VALUE ...]}"
BLOCKS="${2:?usage: run_campaign.sh <s1|s2|s3> <blocks> [KEY=VALUE ...]}"
shift 2
HERE="$(cd "$(dirname "$0")" && pwd)"
COOLDOWN="${COOLDOWN:-60}"
export CAMPAIGN="${CAMPAIGN:-${SCN}_$(date -u +%Y%m%dT%H%MZ)}"

if [[ "$SCN" == s3 ]]; then
  TARGETS="${TARGETS:-apigw kong scg}"     # no rate limiter on the baseline
  LEVELS="${LEVELS:-1 10 50 100 300}"
else
  TARGETS="${TARGETS:-baseline apigw kong scg}"
  LEVELS="-"
fi

echo "Campaign $CAMPAIGN: scenario $SCN, $BLOCKS block(s), targets: $TARGETS, levels: $LEVELS"
for b in $(seq 1 "$BLOCKS"); do
  pos=0
  for t in $(shuf -e $TARGETS); do
    for lvl in $(shuf -e $LEVELS); do
      pos=$((pos+1))
      args=("$@")
      [[ "$lvl" != "-" ]] && args+=("VUS=$lvl")
      BLOCK=$b POSITION=$pos "$HERE/run_one.sh" "$t" "$SCN" "${args[@]}"
      echo "  cooling down ${COOLDOWN}s"; sleep "$COOLDOWN"
    done
  done
done
echo "Campaign $CAMPAIGN finished. Run log: ~/results/run-log.csv (also in S3 results/)."

# Phase 7: CloudWatch resource and gateway metrics for every run (published with a few minutes' delay).
if [[ "${COLLECT:-1}" == 1 ]]; then
  echo "Waiting 4 minutes for CloudWatch, then collecting metrics ..."
  sleep 240
  "$HERE/collect_metrics.sh" "$CAMPAIGN"
fi
