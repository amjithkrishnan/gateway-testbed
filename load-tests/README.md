# Load tests (k6)

| File | Scenario |
|---|---|
| `lib/common.js` | Target and tokens from the environment; LIST / READ / COMPUTE / CREATE patterns; 80:20 GET:POST mix; summary writer |
| `s1_step.js` | **S1 step load**: `ramping-arrival-rate`, `STEP_START`/`STEP_SIZE`/`STEP_MAX` req/s, `STEP_SECONDS` per step. Every request is tagged `step=n`, so the summary has p50/p95/p99, errors and count per step |
| `s2_constant.js` | **S2 constant load**: `constant-arrival-rate` at `RATE` for `DURATION` after a `WARMUP` scenario; per-pattern results |
| `s3_ratelimit.js` | **S3 rate limiting**: offered load `2 × LIMIT` from exactly `VUS` VUs; counts allowed / 429 / other in the core window (first and last 2 min excluded) |
| `run_one.sh` | One run: reset backend → restart gateway → health check → tokens → k6 → upload → run log |
| `run_campaign.sh` | Blocks of runs with the target order shuffled in each block; collects metrics at the end |
| `collect_metrics.sh` | CloudWatch metrics per run window: gateway/backend CPU and memory (Container Insights), API Gateway Count/Latency/IntegrationLatency/4XX/5XX |

Results go to `~/results/<campaign>/` on the load generator and `s3://<bucket>/results/<campaign>/`:
`<run>.summary.json` (all statistics), `<run>.k6.txt` (printed table), `<run>.cpu.log` (load-generator CPU),
and `~/results/run-log.csv` (one row per run).

All targets are driven over HTTP/1.1 (`GODEBUG=http2client=0`) with connection reuse; TLS certificate
checks are off because Kong and SCG use the self-signed test-bed certificate.
