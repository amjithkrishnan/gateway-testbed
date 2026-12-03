#!/usr/bin/env python3
"""Figures and statistics for the results chapter (Phase 12).

Usage (run in the folder that holds the inputs):
    python plots.py [--in <folder>] [--out figures]

Inputs (any that exist are used; missing ones are skipped):
    runs.csv            from summarize.py (all campaigns together: S1, S2 and S3 runs)
    s1_steps.csv        from summarize.py (one row per S1 step)
    security_matrix.csv from smoke_matrix.py

Outputs in <out>/:
    fig_security_matrix.png   check x configuration heatmap (OWASP API Top 10)
    fig_s1_throughput.png     achieved vs offered rate (saturation curve)
    fig_s1_p95.png            p95 latency vs offered rate, SLO line at 500 ms
    fig_s1_capacity.png       maximum throughput per target (median, min-max over runs)
    fig_s2_latency_box.png    p50 / p95 / p99 per run, box plot per target
    fig_s2_overhead.png       latency added by each gateway (median run minus baseline)
    fig_s2_resources.png      gateway CPU and memory at the steady load
    fig_s3_accuracy.png       allowed rate vs number of clients, limit line
    fig_stats_pairwise.png    pairwise p-values and effect sizes for S2 p95
    stats.csv                 Kruskal-Wallis + pairwise Mann-Whitney (Holm) + Cliff's delta
    summary_table.csv         median per target and scenario (for the report tables)

Needs: pandas, matplotlib, scipy  (pip install pandas matplotlib scipy)
"""
import argparse
import itertools
import os
import re

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from scipy import stats

NAMES = {"baseline": "No gateway", "apigw": "AWS API Gateway", "kong": "Kong OSS",
         "scg": "Spring Cloud GW", "kong-hardened": "Kong (hardened)", "scg-hardened": "SCG (hardened)"}
ORDER = ["baseline", "apigw", "kong", "kong-hardened", "scg", "scg-hardened"]
COLORS = {"baseline": "#888780", "apigw": "#D85A30", "kong": "#1D9E75", "kong-hardened": "#5DCAA5",
          "scg": "#534AB7", "scg-hardened": "#AFA9EC"}
MARKERS = {"baseline": "o", "apigw": "s", "kong": "^", "kong-hardened": "v", "scg": "D", "scg-hardened": "d"}
SLO_P95_MS = 500

plt.rcParams.update({"figure.dpi": 150, "savefig.dpi": 200, "font.size": 9, "axes.titlesize": 10,
                     "axes.spines.top": False, "axes.spines.right": False, "axes.grid": True,
                     "grid.alpha": 0.3, "legend.frameon": False})


def ordered(targets):
    return sorted(set(targets), key=lambda t: ORDER.index(t) if t in ORDER else 99)


def label(t):
    return NAMES.get(t, t)


def save(fig, out, name):
    fig.tight_layout()
    fig.savefig(os.path.join(out, name), bbox_inches="tight")
    plt.close(fig)
    print("  wrote", name)


# ------------------------------------------------------------------ statistics
def cliffs_delta(a, b):
    a, b = np.asarray(a, float), np.asarray(b, float)
    if not len(a) or not len(b):
        return np.nan
    gt = sum((x > b).sum() for x in a)
    lt = sum((x < b).sum() for x in a)
    return (gt - lt) / (len(a) * len(b))


def delta_size(d):
    d = abs(d)
    return "negligible" if d < 0.147 else "small" if d < 0.33 else "medium" if d < 0.474 else "large"


def holm(pvals):
    p = np.asarray(pvals, float)
    order = np.argsort(p)
    adj, running = np.empty_like(p), 0.0
    for rank, i in enumerate(order):
        running = max(running, min(1.0, (len(p) - rank) * p[i]))
        adj[i] = running
    return adj


def compare(df, scenario, metric, rows):
    groups = {t: g[metric].dropna().values for t, g in df.groupby("target")}
    groups = {t: v for t, v in groups.items() if len(v) >= 2}
    if len(groups) < 2:
        return None
    targets = ordered(groups)
    try:
        h, p = stats.kruskal(*[groups[t] for t in targets])
    except ValueError:            # all values identical
        h, p = 0.0, 1.0
    n = sum(len(v) for v in groups.values())
    eps2 = h / ((n ** 2 - 1) / (n + 1)) if n > 1 else np.nan   # epsilon-squared effect size
    rows.append({"scenario": scenario, "metric": metric, "test": "Kruskal-Wallis", "a": "all", "b": "",
                 "n_a": n, "n_b": "", "statistic": round(h, 3), "p": p, "p_holm": "",
                 "effect": round(eps2, 3), "effect_size": "epsilon^2"})
    pairs = list(itertools.combinations(targets, 2))
    raw = []
    for a, b in pairs:
        try:
            u, pu = stats.mannwhitneyu(groups[a], groups[b], alternative="two-sided")
        except ValueError:
            u, pu = np.nan, 1.0
        raw.append((a, b, u, pu))
    adj = holm([r[3] for r in raw])
    for (a, b, u, pu), pa in zip(raw, adj):
        d = cliffs_delta(groups[a], groups[b])
        rows.append({"scenario": scenario, "metric": metric, "test": "Mann-Whitney U", "a": a, "b": b,
                     "n_a": len(groups[a]), "n_b": len(groups[b]), "statistic": u, "p": pu,
                     "p_holm": pa, "effect": round(d, 3), "effect_size": f"Cliff's delta ({delta_size(d)})"})
    return targets


# ------------------------------------------------------------------ figures
def fig_security(sm, out):
    cfgs = [c for c in ORDER if c in sm.columns and c != "baseline"] + \
           [c for c in sm.columns if c not in ORDER and c not in ("case", "owasp", "check", "expected")]
    status = np.zeros((len(sm), len(cfgs)))
    text = [[""] * len(cfgs) for _ in range(len(sm))]
    for i, r in sm.reset_index(drop=True).iterrows():
        for j, c in enumerate(cfgs):
            v = str(r.get(c, "") or "")
            code = re.match(r"\d+|none", v)
            text[i][j] = code.group(0) if code else ""
            status[i, j] = 1 if "✓" in v else (-1 if "✗" in v else 0)
    fig, ax = plt.subplots(figsize=(1.25 * len(cfgs) + 4.2, 0.32 * len(sm) + 1.2))
    cmap = matplotlib.colors.ListedColormap(["#F7C1C1", "#F1EFE8", "#C0DD97"])
    ax.imshow(status, cmap=cmap, vmin=-1, vmax=1, aspect="auto")
    for i in range(len(sm)):
        for j in range(len(cfgs)):
            ax.text(j, i, text[i][j], ha="center", va="center", fontsize=8)
    ax.set_xticks(range(len(cfgs)), [label(c) for c in cfgs], rotation=20, ha="right")
    def short(txt, n=46):
        txt = re.sub(r"\s*\(.*$", "", str(txt)).strip()
        return txt if len(txt) <= n else txt[:n].rsplit(" ", 1)[0] + "…"
    ax.set_yticks(range(len(sm)), [f"{r.case} {r.owasp}  {short(r.check)}" for r in sm.itertuples()])
    ax.grid(False)
    ax.set_title("Security checks per configuration (green = secure behaviour, red = not enforced)")
    save(fig, out, "fig_security_matrix.png")


def fig_s1(steps, runs, out):
    if steps is not None and len(steps):
        g = steps.groupby(["target", "offered_rps"]).agg(achieved=("achieved_rps", "median"),
                                                         p95=("p95_ms", "median"),
                                                         p95_lo=("p95_ms", "min"),
                                                         p95_hi=("p95_ms", "max")).reset_index()
        fig, ax = plt.subplots(figsize=(6.4, 4))
        top = g.offered_rps.max()
        ax.plot([0, top], [0, top], ls="--", c="#B4B2A9", lw=1, label="Offered = achieved")
        for t in ordered(g.target):
            d = g[g.target == t]
            ax.plot(d.offered_rps, d.achieved, marker=MARKERS.get(t, "o"), ms=3.5, c=COLORS.get(t), label=label(t))
        ax.set(xlabel="Offered rate (requests/s)", ylabel="Achieved rate (requests/s)",
               title="S1 step load: achieved vs offered throughput (median of runs)")
        ax.legend()
        save(fig, out, "fig_s1_throughput.png")

        fig, ax = plt.subplots(figsize=(6.4, 4))
        for t in ordered(g.target):
            d = g[g.target == t]
            ax.plot(d.offered_rps, d.p95, marker=MARKERS.get(t, "o"), ms=3.5, c=COLORS.get(t), label=label(t))
            ax.fill_between(d.offered_rps, d.p95_lo, d.p95_hi, color=COLORS.get(t), alpha=0.15, lw=0)
        ax.axhline(SLO_P95_MS, ls="--", c="#A32D2D", lw=1, label="SLO p95 = 500 ms")
        ax.set_yscale("log")
        ax.set(xlabel="Offered rate (requests/s)", ylabel="p95 response time (ms, log scale)",
               title="S1 step load: p95 latency vs offered rate (band = min-max of runs)")
        ax.legend()
        save(fig, out, "fig_s1_p95.png")

    if runs is not None and "s1_capacity_rps" in runs:
        s1 = runs[runs.scenario == "s1_step"].copy()
        s1["cap"] = pd.to_numeric(s1.s1_capacity_rps, errors="coerce")
        if s1.cap.notna().any():
            run_max = steps.groupby("run_id").offered_rps.max() if steps is not None else pd.Series(dtype=float)
            s1["capped"] = s1.apply(lambda r: r.run_id in run_max and r.cap >= run_max[r.run_id], axis=1)
            ts = ordered(s1.target)
            fig, ax = plt.subplots(figsize=(6.4, 3.8))
            for k, t in enumerate(ts):
                d = s1[s1.target == t].dropna(subset=["cap"])
                m = d.cap.median()
                capped = bool(d.capped.mean() >= 0.5)
                ax.bar(k, m, color=COLORS.get(t), alpha=0.8, hatch="//" if capped else None, edgecolor="white")
                for j, r in enumerate(d.itertuples()):
                    x = k + (j - (len(d) - 1) / 2) * 0.08
                    ax.scatter(x, r.cap, s=22, zorder=3, edgecolors="black",
                               facecolors="white" if r.capped else "black")
                ax.annotate(f"{m:,.0f}" + ("+" if capped else ""), (k, d.cap.max()), ha="center", va="bottom",
                            fontsize=8, xytext=(0, 4), textcoords="offset points")
            ax.set_xticks(range(len(ts)), [label(t) for t in ts])
            ax.set(ylabel="Maximum throughput (requests/s)",
                   title="S1 capacity: highest step with p95 < 500 ms and errors < 1 %\n"
                         "(bar = median, dots = runs; hollow dot / hatched / + = limit not reached in that run)")
            save(fig, out, "fig_s1_capacity.png")


def fig_s2(s2, out, stat_rows):
    ts = ordered(s2.target)
    fig, axes = plt.subplots(1, 3, figsize=(10, 3.6), sharey=False)
    for ax, (col, name) in zip(axes, [("p50_ms", "p50"), ("p95_ms", "p95"), ("p99_ms", "p99")]):
        data = [s2[s2.target == t][col].dropna().values for t in ts]
        bp = ax.boxplot(data, patch_artist=True, widths=0.6, medianprops={"color": "black"})
        for patch, t in zip(bp["boxes"], ts):
            patch.set_facecolor(COLORS.get(t)); patch.set_alpha(0.75)
        for k, d in enumerate(data, start=1):
            ax.scatter(np.random.default_rng(k).normal(k, 0.05, len(d)), d, s=8, c="black", zorder=3)
        ax.set_xticks(range(1, len(ts) + 1), [label(t) for t in ts], rotation=25, ha="right")
        ax.set_title(f"{name} per run")
        ax.set_ylabel("Response time (ms)")
    nmin, nmax = s2.groupby("target").size().min(), s2.groupby("target").size().max()
    fig.suptitle(f"S2 steady load: response time per run (n = {nmin if nmin == nmax else f'{nmin}-{nmax}'} runs per target)")
    save(fig, out, "fig_s2_latency_box.png")

    if "baseline" in ts:
        base = s2[s2.target == "baseline"][["p50_ms", "p95_ms", "p99_ms"]].median()
        gws = [t for t in ts if t != "baseline"]
        x = np.arange(len(gws)); w = 0.26
        fig, ax = plt.subplots(figsize=(6.4, 3.8))
        for k, (col, name, alpha) in enumerate([("p50_ms", "p50", 0.5), ("p95_ms", "p95", 0.75), ("p99_ms", "p99", 1)]):
            vals = [s2[s2.target == t][col].median() - base[col] for t in gws]
            bars = ax.bar(x + (k - 1) * w, vals, w, label=name, color=[COLORS.get(t) for t in gws], alpha=alpha,
                          edgecolor="black", lw=0.4)
            for b, v in zip(bars, vals):
                ax.annotate(f"{v:.1f}", (b.get_x() + b.get_width() / 2, v), ha="center", va="bottom",
                            fontsize=7, xytext=(0, 2), textcoords="offset points")
        ax.set_xticks(x, [label(t) for t in gws])
        ax.set(ylabel="Added response time vs no gateway (ms)",
               title="S2 gateway overhead (median run minus baseline median)")
        ax.legend(title="Percentile")
        save(fig, out, "fig_s2_overhead.png")

    res = [c for c in ("gateway_cpu_pct_mean", "gateway_mem_mb_max") if c in s2 and s2[c].notna().any()]
    if res:
        gws = [t for t in ts if s2[s2.target == t][res[0]].notna().any()]
        fig, axes = plt.subplots(1, len(res), figsize=(4.2 * len(res), 3.5))
        axes = np.atleast_1d(axes)
        for ax, col, name in zip(axes, res, ["Mean CPU (%)", "Peak memory (MB)"]):
            med = [s2[s2.target == t][col].median() for t in gws]
            sd = [s2[s2.target == t][col].std() for t in gws]
            ax.bar([label(t) for t in gws], med, yerr=sd, capsize=4, color=[COLORS.get(t) for t in gws])
            ax.set_ylabel(name); ax.tick_params(axis="x", rotation=20)
        fig.suptitle("S2 gateway resource use at the steady load (median, error bar = SD)")
        save(fig, out, "fig_s2_resources.png")

    targets = compare(s2, "S2", "p95_ms", stat_rows)
    for m in ("p50_ms", "p99_ms", "gateway_cpu_pct_mean"):
        if m in s2 and s2[m].notna().any():
            compare(s2, "S2", m, stat_rows)
    if targets:
        pw = pd.DataFrame([r for r in stat_rows if r["scenario"] == "S2" and r["metric"] == "p95_ms"
                           and r["test"] == "Mann-Whitney U"])
        n = len(targets)
        P, D = np.full((n, n), np.nan), np.full((n, n), np.nan)
        for r in pw.itertuples():
            i, j = targets.index(r.a), targets.index(r.b)
            P[i, j] = P[j, i] = r.p_holm
            D[i, j], D[j, i] = r.effect, -r.effect
        fig, axes = plt.subplots(1, 2, figsize=(10, 4.2))
        for ax, M, title, cmap, vmin, vmax, fmt in [
                (axes[0], P, "Holm-adjusted p-value (Mann-Whitney U)", "Greens_r", 0, 0.1, "{:.3f}"),
                (axes[1], D, "Cliff's delta (row vs column; + = row slower)", "RdBu_r", -1, 1, "{:+.2f}")]:
            im = ax.imshow(M, cmap=cmap, vmin=vmin, vmax=vmax)
            for i in range(n):
                for j in range(n):
                    if not np.isnan(M[i, j]):
                        dark = (M[i, j] < 0.03) if vmin == 0 else (abs(M[i, j]) > 0.6)
                        ax.text(j, i, fmt.format(M[i, j]), ha="center", va="center", fontsize=8,
                                color="white" if dark else "black")
            ax.set_xticks(range(n), [label(t) for t in targets], rotation=30, ha="right")
            ax.set_yticks(range(n), [label(t) for t in targets])
            ax.grid(False); ax.set_title(title)
            fig.colorbar(im, ax=ax, fraction=0.046)
        fig.suptitle("S2 p95: pairwise comparison of targets")
        save(fig, out, "fig_stats_pairwise.png")


def fig_s3(s3, out, stat_rows):
    s3 = s3.copy()
    s3["vus"] = pd.to_numeric(s3.s3_vus, errors="coerce")
    s3["allowed"] = pd.to_numeric(s3.s3_allowed_rps, errors="coerce")
    limit = pd.to_numeric(s3.s3_limit_rps, errors="coerce").median()
    g = s3.groupby(["target", "vus"]).allowed.agg(["median", "min", "max"]).reset_index()
    fig, ax = plt.subplots(figsize=(6.4, 3.8))
    for t in ordered(g.target):
        d = g[g.target == t].sort_values("vus")
        ax.errorbar(d.vus, d["median"], yerr=[d["median"] - d["min"], d["max"] - d["median"]],
                    marker=MARKERS.get(t, "o"), ms=4, capsize=3, c=COLORS.get(t), label=label(t))
    ax.axhline(limit, ls="--", c="#A32D2D", lw=1, label=f"Configured limit ({limit:.0f} req/s)")
    ax.set_xscale("log")
    xt = sorted(g.vus.dropna().unique())
    ax.set_xticks(xt, [f"{v:.0f}" for v in xt])
    ax.set(xlabel="Concurrent clients (log scale)", ylabel="Allowed requests/s (not 429)",
           title="S3 rate-limit accuracy: allowed rate at twice the limit (median, min-max)")
    ax.legend()
    save(fig, out, "fig_s3_accuracy.png")
    for v in sorted(s3.vus.dropna().unique()):
        compare(s3[s3.vus == v], f"S3 clients={v:.0f}", "allowed", stat_rows)


# ------------------------------------------------------------------ main
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--in", dest="inp", default=".")
    ap.add_argument("--out", default="figures")
    ap.add_argument("--campaign", help="only runs whose campaign folder name matches this regular expression")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    rd = lambda n: pd.read_csv(os.path.join(a.inp, n)) if os.path.exists(os.path.join(a.inp, n)) else None
    runs, steps, sm = rd("runs.csv"), rd("s1_steps.csv"), rd("security_matrix.csv")
    stat_rows = []

    if sm is not None:
        fig_security(sm, a.out)
    if runs is not None and a.campaign:
        runs = runs[runs.campaign.astype(str).str.contains(a.campaign, regex=True)]
        if steps is not None:
            steps = steps[steps.run_id.isin(runs.run_id)]
        print(f"  using {len(runs)} runs from campaigns matching '{a.campaign}'")
    if runs is not None and "params" in runs:
        for (scn, tgt), g in runs.groupby(["scenario", "target"]):
            p = g.params.fillna("").astype(str)
            if scn != "s3_ratelimit" and p.nunique() > 1:
                print(f"WARNING: {scn}/{tgt} mixes runs with different settings: {sorted(p.unique())}"
                      " - use --campaign or summarise only the campaign folders")
    if runs is not None:
        for c in ("p50_ms", "p95_ms", "p99_ms", "gateway_cpu_pct_mean", "gateway_mem_mb_max", "error_rate"):
            if c in runs:
                runs[c] = pd.to_numeric(runs[c], errors="coerce")
        bad = runs[(runs["error_rate"].fillna(0) > 0.01) & (runs.scenario == "s2_constant")] \
            if "error_rate" in runs else runs.iloc[0:0]
        if len(bad):
            print("NOTE: S2 runs with >1 % errors (check before reporting):", ", ".join(bad.run_id))
    if steps is not None or (runs is not None and (runs.scenario == "s1_step").any()):
        fig_s1(steps, runs, a.out)
    if runs is not None and (runs.scenario == "s2_constant").any():
        fig_s2(runs[runs.scenario == "s2_constant"], a.out, stat_rows)
    if runs is not None and (runs.scenario == "s3_ratelimit").any():
        fig_s3(runs[runs.scenario == "s3_ratelimit"], a.out, stat_rows)

    if stat_rows:
        pd.DataFrame(stat_rows).to_csv(os.path.join(a.out, "stats.csv"), index=False)
        print("  wrote stats.csv")
    if runs is not None:
        num = [c for c in ("p50_ms", "p95_ms", "p99_ms", "throughput_rps", "error_rate", "gateway_cpu_pct_mean",
                           "gateway_mem_mb_max", "s1_capacity_rps", "s3_allowed_rps") if c in runs]
        for c in num:
            runs[c] = pd.to_numeric(runs[c], errors="coerce")
        t = runs.groupby(["scenario", "target"])[num].median().round(2)
        t.insert(0, "runs", runs.groupby(["scenario", "target"]).size())
        t.to_csv(os.path.join(a.out, "summary_table.csv"))
        print("  wrote summary_table.csv")


if __name__ == "__main__":
    main()
