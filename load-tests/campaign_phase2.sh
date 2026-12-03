#!/usr/bin/env bash
# Phase 11, part 2 - RATE-LIMIT PROFILE (terraform.tfvars: rate_limit_rps = 100, rate_limit_burst = 100)
#   full smoke test (17/17 incl. G19) + upload -> S3 (3 gateways x 5 client levels x 5 blocks)
# Takes about 15-16 hours. Start it detached:
#   setsid nohup ~/load-tests/campaign_phase2.sh > ~/campaign/phase2.log 2>&1 < /dev/null &
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REGION="${AWS_REGION:-eu-west-1}"; PREFIX="${PREFIX:-testbed}"
STAMP="$(date -u +%Y%m%dT%H%MZ)"
STATE="$HOME/campaign"; mkdir -p "$STATE"
say()   { echo "[$(date -u +%F' '%T) UTC] $*" | tee -a "$STATE/progress.txt"; }
param() { aws ssm get-parameter --region "$REGION" --name "/$PREFIX/$1" --query Parameter.Value --output text; }
BUCKET="$(param infra/results_bucket)"
echo "phase2 $STAMP" > "$STATE/current"

# ---- 1. full smoke test: every required check must pass, including G19 (429s = limit of 100 active)
say "PHASE 2 started ($STAMP). Full smoke test (rate-limit profile) ..."
SM="$STATE/smoke_final_$STAMP"; mkdir -p "$SM"; cd "$SM"
for t in apigw kong scg; do
  if "$HOME/tools/smoke-gateway.sh" "$(param "targets/$t")" "$t" > "smoke_${t}.txt" 2>&1; then
    say "  $t: $(grep '^Required' "smoke_${t}.txt")"
  else
    say "ABORT: $t did not pass all required checks: $(grep '^Required' "smoke_${t}.txt"). See $SM/smoke_${t}.txt"
    say "       If only G19 failed, rate_limit_rps is not 100 yet (terraform apply, wait 3 minutes, start again)."
    exit 1
  fi
done
aws s3 cp "$SM/" "s3://$BUCKET/smoke/final_$STAMP/" --recursive --region "$REGION" --quiet
say "  smoke results uploaded to s3://$BUCKET/smoke/final_$STAMP/"
cd "$HERE"

# ---- 2. S3 rate limiting: limit 100, offered 200 req/s, 1/10/50/100/300 clients, 10 min, 2-min edges
say "START S3 (75 runs)"
CAMPAIGN="final_s3_$STAMP" "$HERE/run_campaign.sh" s3 5 LIMIT=100 DURATION=600s EDGE_SECONDS=120
say "DONE  S3"

aws s3 cp "$STATE/" "s3://$BUCKET/campaign-logs/" --recursive --region "$REGION" --quiet
touch "$STATE/phase2.done"; echo "phase2 finished" > "$STATE/current"
say "PHASE 2 FINISHED. Campaign complete - you can run terraform destroy."
