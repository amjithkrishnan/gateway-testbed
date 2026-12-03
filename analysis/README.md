# Analysis helpers (standard-library Python 3)

| Script | Input | Output |
|---|---|---|
| `summarize.py <campaign-folder> ...` | `*.summary.json`, `*.metrics.json`, `run-log.csv` | `runs.csv` (one row per run), `s1_steps.csv` (one row per S1 step), overview table, API Gateway request cost |
| `smoke_matrix.py <folder>` | `smoke_*.csv` from `scripts/smoke-gateway.sh` | `security_matrix.csv` (check × configuration) |

| `plots.py [--in .] [--out figures]` | `runs.csv`, `s1_steps.csv`, `security_matrix.csv` | campaign figures (security matrix, S1 throughput/p95/capacity, S2 box plots/overhead/resources, S3 accuracy, pairwise statistics), `stats.csv` (Kruskal-Wallis, Mann-Whitney with Holm correction, Cliff's delta), `summary_table.csv` |
| `pilot_plots.py [--out figures_pilot]` | numbers from `docs/pilot-decisions.md` | pilot figures (indicative only) |

`summarize.py` and `smoke_matrix.py` run on the load generator (`python3`) or on Windows (`py`).
`plots.py` and `pilot_plots.py` need `pip install pandas matplotlib scipy` and are meant for your PC.
