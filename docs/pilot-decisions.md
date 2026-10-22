# Pilot decisions

Date of pilot: 
Environment: instance types ___ / backend tasks ___ / k6 v1.8.0

| Parameter | Decided value | Evidence (file / number) |
|---|---|---|
| Instance types (backend, gateways, load generator) | | |
| Backend tasks / hosts | | baseline S1 capacity = ___ vs highest gateway = ___ |
| S1 STEP_START / STEP_SIZE / STEP_MAX / STEP_SECONDS | | S1 capacities: apigw ___ kong ___ scg ___ baseline ___ |
| S2 RATE / DURATION / WARMUP | | lowest gateway capacity ___ × 0.6 |
| Rate limit (rps / burst) | | |
| S3 LEVELS / DURATION / EDGE_SECONDS | | |
| Runs per target (blocks) | | CV of p95 in pilot S2: apigw ___ kong ___ scg ___ |
| Projected campaign time / cost | | |
| Scope reductions (if any) | | |
