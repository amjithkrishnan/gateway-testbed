#!/usr/bin/env python3
"""Turn k6 summaries + CloudWatch metrics into one row per run (Phase 10 pilot, Phase 12 input).

Usage:
    python3 summarize.py <results-dir> [<results-dir> ...]

<results-dir> is a campaign folder (e.g. ~/results/s2_20261011T1000Z or
results\\campaigns\\s2_20261011T1000Z) containing <run>.summary.json and, optionally,
<run>.metrics.json. The run log (run-log.csv) is looked up next to the folder or one level up.

Writes into the current directory:
    runs.csv      one row per run: latency percentiles, throughput, errors, resources, S3 counts
    s1_steps.csv  one row per S1 step: offered vs achieved rate, p95, errors, within-SLO flag
and prints a per-target overview plus the API Gateway request count and its cost.
Standard library only (runs on the load generator and on Windows).
"""
import csv
import glob
import json
import os
import statistics
import sys

APIGW_USD_PER_MILLION = 3.50   # REST API, first 333M requests/month (eu-west-1); check current price
SLO_P95_MS = 500.0
SLO_ERR = 0.01


def seconds(v, default=None):
    if v is None:
        return default
    s = str(v).strip()
    if s.endswith("ms"):
        return float(s[:-2]) / 1000
    if s.endswith("m"):
        return float(s[:-1]) * 60
    return float(s.rstrip("s"))


def metric(m, name, key):
    v = m.get(name, {}).get("values", {})
    return v.get(key)


def load_run_log(folder):
    for cand in (os.path.join(folder, "run-log.csv"),
                 os.path.join(os.path.dirname(os.path.abspath(folder)), "run-log.csv")):
        if os.path.exists(cand):
            with open(cand, newline="") as f:
                return {r["run_id"]: r for r in csv.DictReader(f)}
    return {}


def main(folders):
    runs, steps = [], []
    for folder in folders:
        log = load_run_log(folder)
        for path in sorted(glob.glob(os.path.join(folder, "*.summary.json"))):
            with open(path) as f:
                s = json.load(f)
            m, meta = s["metrics"], s.get("meta", {})
            run_id, scn = s["run_id"], s["scenario"]
            mpath = path.replace(".summary.json", ".metrics.json")
            cw = {}
            if os.path.exists(mpath):
                with open(mpath) as f:
                    cw = json.load(f).get("derived", {})
            lg = log.get(run_id, {})

            sel = {"s1_step": "{scenario:main}", "s2_constant": "{scenario:main}",
                   "s3_ratelimit": "{phase:core}"}.get(scn, "{scenario:main}")
            d = "http_req_duration" + sel
            count = metric(m, "http_reqs" + sel, "count") or 0
            if scn == "s2_constant":
                dur = seconds(meta.get("duration"), 600)
            elif scn == "s3_ratelimit":
                dur = meta.get("core_seconds")
            else:
                dur = ((s.get("test_run_duration_ms") or 0) / 1000 - (meta.get("warmup_s") or 0)) or None

            row = {
                "run_id": run_id, "campaign": os.path.basename(os.path.normpath(folder)),
                "target": s["target"], "scenario": scn,
                "block": lg.get("block", ""), "position": lg.get("position", ""),
                "params": lg.get("params", ""),
                "count": count,
                "throughput_rps": round(count / dur, 2) if dur else "",
                "p50_ms": metric(m, d, "med"), "p90_ms": metric(m, d, "p(90)"),
                "p95_ms": metric(m, d, "p(95)"), "p99_ms": metric(m, d, "p(99)"),
                "mean_ms": metric(m, d, "avg"), "max_ms": metric(m, d, "max"),
                "error_rate": metric(m, "http_req_failed" + sel, "rate"),
                "dropped_iterations": metric(m, "dropped_iterations", "count") or 0,
                "lg_cpu_max": lg.get("lg_cpu_max", ""), "k6_exit": lg.get("k6_exit", ""),
                "gateway_cpu_pct_mean": cw.get("gateway_cpu_pct_mean"),
                "gateway_cpu_pct_max": cw.get("gateway_cpu_pct_max"),
                "gateway_mem_mb_max": cw.get("gateway_mem_mb_max"),
                "backend_cpu_pct_mean": cw.get("backend_cpu_pct_mean"),
                "apigw_overhead_ms_mean": cw.get("apigw_overhead_ms_mean"),
                "total_requests": metric(m, "http_reqs", "count") or 0,
            }
            if scn == "s3_ratelimit":
                a = metric(m, "rl_allowed{phase:core}", "count") or 0
                l = metric(m, "rl_limited{phase:core}", "count") or 0
                o = metric(m, "rl_other{phase:core}", "count") or 0
                tot = a + l + o
                row.update({
                    "s3_limit_rps": meta.get("limit_rps"), "s3_vus": meta.get("vus"),
                    "s3_allowed_rps": round(a / dur, 2) if dur else "",
                    "s3_spillover_pct": round(100 * (a / dur - meta["limit_rps"]) / meta["limit_rps"], 2)
                                        if dur and meta.get("limit_rps") else "",
                    "s3_limited_rate": round(l / tot, 4) if tot else "",
                    "s3_other_fail_rate": round(o / tot, 4) if tot else "",
                })
            runs.append(row)

            if scn == "s1_step":
                rates = meta.get("rates_rps", [])
                step_s = meta.get("step_seconds", 180)
                capacity = None
                for i, offered in enumerate(rates, start=1):
                    sl = f"{{scenario:main,step:{i}}}"
                    c = metric(m, "http_reqs" + sl, "count")
                    if not c:
                        break                       # aborted before this step
                    p95 = metric(m, "http_req_duration" + sl, "p(95)")
                    err = metric(m, "http_req_failed" + sl, "rate") or 0.0
                    achieved = c / step_s
                    ok = p95 is not None and p95 < SLO_P95_MS and err < SLO_ERR and achieved >= 0.95 * offered
                    if ok:
                        capacity = offered
                    steps.append({"run_id": run_id, "target": s["target"], "step": i,
                                  "offered_rps": offered, "achieved_rps": round(achieved, 1),
                                  "p50_ms": metric(m, "http_req_duration" + sl, "med"),
                                  "p95_ms": p95, "p99_ms": metric(m, "http_req_duration" + sl, "p(99)"),
                                  "error_rate": err, "within_slo": ok})
                row["s1_capacity_rps"] = capacity

    if not runs:
        print("no *.summary.json files found"); return 1

    cols = []
    for r in runs:
        for k in r:
            if k not in cols:
                cols.append(k)
    with open("runs.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols); w.writeheader(); w.writerows(runs)
    if steps:
        with open("s1_steps.csv", "w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=list(steps[0])); w.writeheader(); w.writerows(steps)

    # ---- overview: median over runs, per scenario and target
    def med(vals):
        vals = [v for v in vals if isinstance(v, (int, float))]
        return round(statistics.median(vals), 2) if vals else "-"

    print(f"{'scenario':<14}{'target':<10}{'runs':>5}{'p50':>9}{'p95':>9}{'p99':>9}{'err%':>7}"
          f"{'rps':>9}{'gwCPU%':>8}{'gwMB':>7}{'beCPU%':>8}{'lgCPU':>7}{'S1cap':>7}{'S3allow':>8}")
    keyset = sorted({(r["scenario"], r["target"]) for r in runs})
    for scn, tgt in keyset:
        rs = [r for r in runs if r["scenario"] == scn and r["target"] == tgt]
        err = med([r["error_rate"] for r in rs])
        print(f"{scn:<14}{tgt:<10}{len(rs):>5}{med([r['p50_ms'] for r in rs]):>9}"
              f"{med([r['p95_ms'] for r in rs]):>9}{med([r['p99_ms'] for r in rs]):>9}"
              f"{(round(err * 100, 2) if err != '-' else '-'):>7}{med([r['throughput_rps'] for r in rs]):>9}"
              f"{med([r['gateway_cpu_pct_mean'] for r in rs]):>8}{med([r['gateway_mem_mb_max'] for r in rs]):>7}"
              f"{med([r['backend_cpu_pct_mean'] for r in rs]):>8}"
              f"{med([float(r['lg_cpu_max']) for r in rs if r['lg_cpu_max'] not in ('', 'NA')]):>7}"
              f"{med([r.get('s1_capacity_rps') for r in rs]):>7}{med([r.get('s3_allowed_rps') for r in rs]):>8}")

    apigw_req = sum(r["total_requests"] for r in runs if r["target"] == "apigw")
    print(f"\nAPI Gateway requests in these runs: {apigw_req:,} "
          f"= about US${apigw_req / 1e6 * APIGW_USD_PER_MILLION:.2f} at ${APIGW_USD_PER_MILLION}/million")
    hot = [r["run_id"] for r in runs if r["lg_cpu_max"] not in ("", "NA") and float(r["lg_cpu_max"]) > 70]
    if hot:
        print("WARNING: load generator above 70 % CPU in:", ", ".join(hot))
    print("Wrote runs.csv" + (" and s1_steps.csv" if steps else ""))
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__); sys.exit(2)
    sys.exit(main(sys.argv[1:]))
