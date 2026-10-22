# Phase 10: Pilot

The pilot fixes every open parameter of the campaign **from data**, checks that neither the backend nor the load generator is the bottleneck, and projects the campaign's time and cost before you spend it.

## 0. Instance types (decide first)

| Option | Instance types | Validity |
|---|---|---|
| **Paid plan (recommended)** | backend and gateways `c5.large`, load generator `c5.xlarge` | Fixed CPU performance, as planned in the methodology |
| Stay on the Free plan | `c7i-flex.large` everywhere | Flex instances may run below full CPU, a threat to validity you must report; the load generator has 2 vCPUs only |

Upgrading keeps your remaining credits. If you upgrade, set in `terraform.tfvars`:

```hcl
backend_instance_type = "c5.large"
gateway_instance_type = "c5.large"
loadgen_instance_type = "c5.xlarge"
```

Whatever you choose, **use the same types for the pilot and the campaign.**

## 1. Performance profile and a fresh environment

In `terraform.tfvars`:

```hcl
rate_limit_rps   = 10000     # performance profile: limiter runs but never triggers
rate_limit_burst = 10000
kong_hardened    = false
scg_hardened     = false
```

Then apply (twice, with `make-kong-key.ps1` between, if the environment was rebuilt), upload the scripts and the analysis folder, and connect:

```powershell
cd C:\Dev\gateway-testbed
$B = terraform -chdir=infra/envs/testbed output -raw results_bucket
aws s3 sync load-tests "s3://$B/load-tests/" --exclude "*.md"
aws s3 sync scripts "s3://$B/tools/" --exclude "*" --include "*.sh"
aws s3 sync analysis "s3://$B/load-tests/analysis/" --exclude "*.md"
aws ssm start-session --target (terraform -chdir=infra/envs/testbed output -raw loadgen_instance_id)
```

On the load generator: `bash`, then `testbed-sync`, then `cd ~/load-tests`.

## 2. Pilot S1: find each target's capacity

Short 1-minute steps from 100 to 2,000 req/s, one run per target:

```bash
COOLDOWN=30 ./run_campaign.sh s1 1 STEP_START=100 STEP_SIZE=100 STEP_MAX=2000 STEP_SECONDS=60
python3 analysis/summarize.py ~/results/s1_*/
```

It takes 30–80 minutes (each run stops early once its target is overloaded). Check `S1cap` per target in the overview, and `s1_steps.csv` for the step where p95 or errors break.

**Bottleneck checks (important):**

| Check | Where | If it fails |
|---|---|---|
| Load generator CPU < 70 % at every target's capacity | `lgCPU` column, WARNING lines | Lower `STEP_MAX`, or use c5.xlarge |
| Backend is not the limit: **baseline capacity ≥ 1.5 × the highest gateway capacity** | `S1cap` for `baseline` vs gateways; `beCPU%` | Set `backend_task_count = 4` and `backend_host_count = 2`, apply, repeat step 2 |
| No target errors at low steps | `s1_steps.csv`, steps 1–3 | Fix before going on |

If the baseline saturates at about the same rate as the fastest gateway, S1 would be measuring the backend, not the gateways. Scale the backend first.

## 3. Pilot S2 and variance: how stable is a run?

Choose `RATE` = 60 % of the **lowest gateway** S1 capacity (round down to a multiple of 10). Then run three short blocks:

```bash
COOLDOWN=30 ./run_campaign.sh s2 3 RATE=<rate> DURATION=300s WARMUP=60s
python3 analysis/summarize.py ~/results/s2_*/
```

From `runs.csv`, for each target compute the **coefficient of variation (SD / mean) of p95** over the 3 runs:
- **Below about 10 %:** 10 runs per target is comfortably enough. Say so in the methodology.
- **Clearly higher:** check `lg_cpu_max` and the gateway CPU first. Otherwise consider longer runs.

Also check the SCG warm-up. If its p99 over the first runs is much higher than later ones, raise `WARMUP` (for example 120s) **for all targets**.

## 4. Pilot S3: rate limiting

Return to the rate-limit profile (`rate_limit_rps = 100`, `rate_limit_burst = 100`), apply, wait for Kong and SCG to restart, then:

```bash
LEVELS="1 10 100" COOLDOWN=30 ./run_campaign.sh s3 1 LIMIT=100 DURATION=300s EDGE_SECONDS=60
python3 analysis/summarize.py ~/results/s3_*/
```

Look at `s3_allowed_rps` (should be close to 100), `s3_spillover_pct` and `s3_other_fail_rate`. With `VUS=1`, the offered 200 req/s may not be reachable (one VU at about 8 ms per request gives at most about 125 req/s, and `dropped_iterations` shows this). That's expected, and part of what the concurrency levels show.

## 5. Decisions to record (`docs/pilot-decisions.md`)

| Parameter | Decided value | Evidence |
|---|---|---|
| Instance types | | step 0 |
| Backend tasks / hosts | | step 2 bottleneck check |
| S1 `STEP_START` / `STEP_SIZE` / `STEP_MAX` / `STEP_SECONDS` | e.g. about 10 steps up to 1.2 × the highest gateway capacity, 180 s | step 2 |
| S2 `RATE`, `DURATION`, `WARMUP` | 60 % of the lowest gateway capacity, 600 s, 60–120 s | steps 2–3 |
| Rate limit (`LIMIT`, burst) | | step 4 |
| S3 `LEVELS`, `DURATION` | 1 10 50 100 300, 600 s | step 4 |
| Runs per target (blocks) | 10 | step 3 variance |

## 6. Project time and cost before the campaign

`summarize.py` prints the number of API Gateway requests in the analysed runs and their cost at US$3.50 per million. Scale it up:

```
campaign API Gateway cost ≈ (pilot apigw requests per run) × (campaign run length / pilot run length) × runs
```

| Item | Rough guide |
|---|---|
| Wall-clock time | S1 ≈ steps × 3 min per target; S2 ≈ 15 min per target; S3 ≈ levels × 12 min per target; × 10 blocks |
| Infrastructure | about US$0.50–0.70 per hour with c5 instances while the environment is up |
| API Gateway requests | from the formula above. S1 is the biggest: a run up to 2,000 req/s with 3-minute steps is about 4 million requests (about US$14) |

If the projection exceeds your budget, reduce in this order:
1. S3 levels (for example `1 10 100`);
2. S1 `STEP_SECONDS` to 120;
3. blocks for S3 only.

Write down the reductions as scope decisions.

**Done when:** `docs/pilot-decisions.md` is filled in, the bottleneck checks pass, and the projected campaign cost fits your remaining credits.
