# Phase 8: Load generator and k6 scripts

## What this creates

| Resource | Details |
|---|---|
| EC2 `testbed-loadgen` | `loadgen_instance_type` (c5.xlarge for the campaign; **c7i-flex.large** on the Free plan), primary AZ, 30 GB disk, Session Manager only |
| Bootstrap | k6 **v1.8.0** (pinned), `sysstat`, `jq`, network tuning, and the `testbed-sync` helper |
| SSM parameters | `/testbed/targets/{baseline,apigw,kong,scg}` (URLs) and `/testbed/infra/{results_bucket,cluster}` for the runner |
| IAM | The load generator role may now list, describe and restart ECS services (to reset the backend and restart gateways between runs) |

API Gateway's throttle values are capped automatically at its account limits (10,000 req/s, burst 5,000).

## Rate-limit profiles (important for the campaign)

| Profile | Use for | `terraform.tfvars` |
|---|---|---|
| **Performance** | S1, S2 | `rate_limit_rps = 10000` and `rate_limit_burst = 10000`: the limiter still runs on every request (so its cost is measured) but never triggers |
| **Rate limit** | S3 | `rate_limit_rps = 100` and `rate_limit_burst = 100` (the pilot may change these) |

Change the two lines, run `terraform apply`, and Kong and SCG redeploy automatically (about 2 minutes).

## 1. Settings

Extract `phase8-update.zip` into `C:\Dev\gateway-testbed`, then edit `infra\envs\testbed\terraform.tfvars` (`notepad` it) so it contains:

```hcl
loadgen_instance_type = "c7i-flex.large"   # Free plan; c5.xlarge after upgrading
enable_test_instance  = false              # the load generator replaces it
scg_hardened          = false
```

## 2. Apply

```powershell
$env:AWS_PROFILE = "testbed"
cd C:\Dev\gateway-testbed\infra\envs\testbed
terraform init
terraform apply
```

If the environment was destroyed, it stops at Kong with "older user pool". Run `..\..\..\scripts\make-kong-key.ps1`, then `terraform apply` again, as in Phase 6.

## 3. Upload the scripts

```powershell
cd C:\Dev\gateway-testbed
$B = terraform -chdir=infra/envs/testbed output -raw results_bucket
aws s3 sync scripts "s3://$B/tools/" --exclude "*" --include "*.sh"
aws s3 sync load-tests "s3://$B/load-tests/" --exclude "*.md"
$LG = terraform -chdir=infra/envs/testbed output -raw loadgen_instance_id
aws ssm start-session --target $LG
```

Run the `aws s3 sync` lines again whenever a script changes, and `testbed-sync` on the load generator.

## 4. On the load generator

```bash
bash
cat /var/log/loadgen-ready          # "loadgen bootstrap complete" (wait 2-3 minutes after the first boot)
k6 version                          # k6 v1.8.0
testbed-sync
cd ~/load-tests
COOLDOWN=15 ./run_campaign.sh s2 1 RATE=50 DURATION=60s WARMUP=10s
```

This is the Phase 8 check: one 1-minute S2 run on each of the four targets, in a random order. It takes about 10 minutes, because Kong and SCG are restarted before their runs. Each run prints a table like:

```
=== s2_constant | target=kong | run=20261011T101500Z_kong_s2 ===
sub-metric                                              count      p50      p95      p99    err%
{scenario:main,pattern:COMPUTE}                           600     ...
{scenario:main}                                          3000     ...
  k6 exit 0 | load-generator CPU mean 6.0% max 14.0%
```

**Done when:** four runs show `err% 0` on `{scenario:main}` and `k6 exit 0`, and `ls ~/results/s2_*/` lists four `.summary.json` files.

Then download everything to your PC:

```powershell
aws s3 sync "s3://$B/results/" C:\Dev\gateway-testbed\results\campaigns\
```

## What the pieces record (for your methodology)

- **Unit of analysis = run.** Each `summary.json` holds p50, p90, p95, p99, max, request count and error rate. For S1 these are per step, for S2 per pattern, and for S3 for the core window. k6 computes them from every sample, so no raw export is needed (`RAW=1` adds a gzipped sample CSV if you want one).
- **Run independence:** before each run, the backend data store is reset on both backend tasks and the Kong or SCG task is restarted. API Gateway can't be restarted; note that.
- **Randomised order:** `shuf` shuffles the targets in every block. The order is recorded in `run-log.csv` (`block`, `position`).
- **Client check:** `run-log.csv` records the load generator's mean and maximum CPU. Runs above 70 % print a warning and should be repeated or excluded.
- **HTTP/1.1 everywhere** and connection reuse (k6's default); 80:20 GET:POST mix in S1 and S2; READ only in S3.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `k6: command not found` | The bootstrap is still running or failed: `sudo tail -50 /var/log/cloud-init-output.log` |
| `no URL for target 'scg'` | `scg_image` isn't set, so SCG doesn't exist; run with `TARGETS="baseline apigw kong"` |
| `target not healthy` | The gateway didn't come back after the restart; check `aws ecs describe-services` and its logs |
| `AccessDeniedException ... ecs:UpdateService` | The new IAM policy isn't applied yet; run `terraform apply` again |
| Many `dropped_iterations` | The target is too slow for the rate with `MAX_VUS` VUs. Expected near saturation in S1; in S2 the rate is too high |
| CPU warning (> 70 %) | The load generator is the bottleneck: lower the rate, or use c5.xlarge after upgrading |
