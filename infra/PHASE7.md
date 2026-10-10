# Phase 7: Monitoring (resource use per run)

## Approach

The research needs **operational overhead per run**: how much CPU and memory each gateway uses, and how busy the backend is, during exactly the window of each measurement run. Everything needed is already recorded by AWS, so this phase adds **no new servers**:

| Data | Source | Already on? |
|---|---|---|
| Gateway CPU and memory (Kong, SCG) | ECS **Container Insights**, per service, 1-minute | Yes (Phase 2 cluster setting) |
| Backend CPU and memory | ECS Container Insights | Yes |
| AWS API Gateway: requests, latency, *integration* latency, 4XX, 5XX | `AWS/ApiGateway` API-level metrics, 1-minute | Yes (free) |
| Load-generator CPU | `vmstat` during each run (`*.cpu.log`, `run-log.csv`) | Yes (Phase 8) |

`load-tests/collect_metrics.sh` queries CloudWatch for each run's time window (plus one minute either side) and writes `<run_id>.metrics.json` next to the k6 summary: all 1-minute datapoints, plus mean and max. Derived values:

| Field | Meaning |
|---|---|
| `gateway_cpu_pct_mean` / `_max` | Gateway task CPU used as a % of its reservation (2 vCPU) |
| `gateway_mem_mb_max` | Peak gateway memory (MB) |
| `backend_cpu_pct_mean` | Backend CPU as a % of its reservation; check it isn't the bottleneck |
| `apigw_overhead_ms_mean` | API Gateway only: `Latency − IntegrationLatency`, the time spent inside the managed service |

`run_campaign.sh` runs the collector automatically 4 minutes after the last run of a campaign (`COLLECT=0` turns this off). You can also run it by hand at any time: `./collect_metrics.sh <campaign>`.

### Why not Prometheus and Grafana (state this in your methodology)

- **Same source for all.** Container Insights measures every self-hosted target the same way, from outside the process, so no gateway-specific exporter can bias the comparison.
- **Nothing to run.** No extra instance means nothing that could compete for resources or add cost.
- **Comparable for AWS.** API Gateway has no CPU to measure (it's managed). The comparable figure is its internal processing time (`Latency − IntegrationLatency`), which CloudWatch provides.

**Limitation:** resolution is 1 minute, which is fine for 10-minute runs but coarse for S1 steps (3 minutes, so about 3 points per step).

## Steps

1. Extract `phase7-update.zip` into `C:\Dev\gateway-testbed`.
2. Apply, because the load generator's IAM role gains `cloudwatch:GetMetricData`:
   ```powershell
   $env:AWS_PROFILE = "testbed"
   cd C:\Dev\gateway-testbed\infra\envs\testbed
   terraform apply
   ```
   If the environment was destroyed, run the usual two applies with `make-kong-key.ps1` between them.
3. Upload the scripts:
   ```powershell
   cd C:\Dev\gateway-testbed
   $B = terraform -chdir=infra/envs/testbed output -raw results_bucket
   aws s3 sync load-tests "s3://$B/load-tests/" --exclude "*.md"
   aws s3 sync scripts "s3://$B/tools/" --exclude "*" --include "*.sh"
   ```
4. On the load generator (`aws ssm start-session --target <loadgen_instance_id>`):
   ```bash
   bash
   testbed-sync
   cd ~/load-tests
   COOLDOWN=15 ./run_campaign.sh s2 1 RATE=50 DURATION=120s WARMUP=30s
   ```
   The campaign ends with "Waiting 4 minutes for CloudWatch" and then one line per run, for example:
   ```
   20261011T101500Z_kong_s2   {"backend_cpu_pct_mean":3.2,"gateway_cpu_pct_mean":4.1,"gateway_cpu_pct_max":6.0,"gateway_mem_mb_max":412,"apigw_overhead_ms_mean":null}
   ```

**Done when:** each run has a `.metrics.json`, with gateway CPU and memory filled in for kong and scg, and `apigw_overhead_ms_mean` filled in for apigw.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `AccessDenied ... cloudwatch:GetMetricData` | The IAM change isn't applied; run `terraform apply` |
| All values `null` | Collected too soon. Wait 5 minutes and run `./collect_metrics.sh <campaign>` again |
| `gateway_*` null for kong/scg | Check that Container Insights is on: `aws ecs describe-clusters --clusters testbed-cluster --include SETTINGS` |
| `apigw_*` null | The API name or stage changed; the script expects `testbed-apigw` and stage `v1` |
