# Analysis helpers (standard-library Python 3)

| Script | Input | Output |
|---|---|---|
| `summarize.py <campaign-folder> ...` | `*.summary.json`, `*.metrics.json`, `run-log.csv` | `runs.csv` (one row per run), `s1_steps.csv` (one row per S1 step), overview table, API Gateway request cost |
| `smoke_matrix.py <folder>` | `smoke_*.csv` from `scripts/smoke-gateway.sh` | `security_matrix.csv` (check × configuration) |

Both run on the load generator (`python3`) or on Windows (`py`).
