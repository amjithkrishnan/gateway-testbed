#!/usr/bin/env bash
# Phase 11, part 1 - PERFORMANCE PROFILE (terraform.tfvars: rate_limit_rps = 10000, rate_limit_burst = 10000)
#   smoke check -> S2 (10 blocks) -> S1 baseline/Kong/SCG (5) -> S1 AWS to 2,000 (5) -> S1 AWS 2,000-5,000 (3)
# Takes about 18-20 hours. Start it detached so it survives closing the session:
#   setsid nohup ~/load-tests/campaign_phase1.sh > ~/campaign/phase1.log 2>&1 < /dev/null &
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REGION="${AWS_REGION:-eu-west-1}"; PREFIX="${PREFIX:-testbed}"
STAMP="$(date -u +%Y%m%dT%H%MZ)"
STATE="$HOME/campaign"; mkdir -p "$STATE"
say()   { echo "[$(date -u +%F' '%T) UTC] $*" | tee -a "$STATE/progress.txt"; }
param() { aws ssm get-parameter --region "$REGION" --name "/$PREFIX/$1" --query Parameter.Value --output text; }
BUCKET="$(param infra/results_bucket)"
echo "phase1 $STAMP" > "$STATE/current"

# ---- 1. smoke check: all required checks except G19 must pass, and G19 must NOT see 429s
#         (no 429 = the performance profile is active, so the limiter cannot distort S1/S2)
say "PHASE 1 started ($STAMP). Smoke check (performance profile) ..."
mkdir -p "$STATE/smoke_perf_$STAMP"; cd "$STATE/smoke_perf_$STAMP"
for t in apigw kong scg; do
  "$HOME/tools/smoke-gateway.sh" "$(param "targets/$t")" "${t}-perf" > "smoke_${t}.txt" 2>&1
  csv="$(ls -t smoke_${t}-perf_*.csv 2>/dev/null | head -1)"
  [[ -n "$csv" ]] || { say "ABORT: smoke test for $t produced no results (see $PWD/smoke_${t}.txt)"; exit 1; }
  other_fail=$(awk -F, 'NR>1 && $NF=="FAIL" && $1!="G19"' "$csv" | wc -l)
  g19=$(awk -F, '$1=="G19"{print $(NF-1)}' "$csv")
  if (( other_fail > 0 )); then say "ABORT: $t failed $other_fail required check(s): $PWD/$csv"; exit 1; fi
  if [[ "$g19" == 429 ]]; then say "ABORT: $t returned 429s - rate_limit_rps is still 100. Set 10000, terraform apply, start again."; exit 1; fi
  say "  $t OK (G19 no 429, as expected in the performance profile)"
done
cd "$HERE"

run() {  # run <label> <env...> -- <run_campaign args>
  local label="$1"; shift
  say "START $label"
  env "$@" "$HERE/run_campaign.sh" "${RC_ARGS[@]}"
  say "DONE  $label"
}

# ---- 2. S2 steady load: 4 targets x 10 blocks, 800 req/s, 10 minutes (~9 h)
RC_ARGS=(s2 10 RATE=800 DURATION=600s WARMUP=60s)
run "S2 (40 runs)" CAMPAIGN="final_s2_$STAMP"

# ---- 3. S1 step load, baseline/Kong/SCG: 500-4,500 req/s, steps of 250, 2 min (~8 h)
RC_ARGS=(s1 5 STEP_START=500 STEP_SIZE=250 STEP_MAX=4500 STEP_SECONDS=120)
run "S1 baseline/Kong/SCG (15 runs)" CAMPAIGN="final_s1_$STAMP" TARGETS="baseline kong scg"

# ---- 4. S1 AWS API Gateway: same steps, capped at 2,000 req/s for cost (~1.5 h)
RC_ARGS=(s1 5 STEP_START=500 STEP_SIZE=250 STEP_MAX=2000 STEP_SECONDS=120)
run "S1 AWS to 2,000 (5 runs)" CAMPAIGN="final_s1aws_$STAMP" TARGETS="apigw"

# ---- 5. S1 AWS extra: 2,000-5,000 req/s, steps of 500, 1 min (~30 min)
RC_ARGS=(s1 1 STEP_START=2000 STEP_SIZE=500 STEP_MAX=5000 STEP_SECONDS=60)
run "S1 AWS 2,000-5,000 (1 run)" CAMPAIGN="final_s1awsext_$STAMP" TARGETS="apigw"

aws s3 cp "$STATE/" "s3://$BUCKET/campaign-logs/" --recursive --region "$REGION" --quiet
touch "$STATE/phase1.done"; echo "phase1 finished" > "$STATE/current"
say "PHASE 1 FINISHED. Next: set rate_limit_rps = 100 and rate_limit_burst = 100, terraform apply, then start campaign_phase2.sh"
