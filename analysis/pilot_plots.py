#!/usr/bin/env python3
"""Pilot-study figures (31 October 2026) from the numbers in docs/pilot-decisions.md and the
Phase 9 smoke-test matrix. These are indicative only; the campaign figures come from plots.py.

Usage:  python pilot_plots.py [--out figures_pilot]
Needs:  matplotlib, numpy
"""
import argparse
import os

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

from plots import COLORS, MARKERS, NAMES, save   # same colours and names as the campaign figures

# ---- Phase 9 security matrix: outcome of every check on every configuration
CFGS = ["apigw", "kong", "kong-hardened", "scg", "scg-hardened"]
CHECKS = [  # case, OWASP, description, kind, HTTP status per configuration (Phase 9 security_matrix.csv)
    ("G01", "-",    "Public health route, no token",          "REQ", ["200"] * 5),
    ("G02", "API2", "No token",                                "REQ", ["401"] * 5),
    ("G03", "API2", "Malformed token",                         "REQ", ["401"] * 5),
    ("G04", "API2", "Tampered signature",                      "REQ", ["403"] + ["401"] * 4),
    ("G05", "-",    "List items (reader)",                     "REQ", ["200"] * 5),
    ("G06", "-",    "Read one item (reader)",                  "REQ", ["200"] * 5),
    ("G07", "-",    "Compute endpoint (reader)",               "REQ", ["200"] * 5),
    ("G08", "-",    "Create item (writer)",                    "REQ", ["201"] * 5),
    ("G09", "API5", "Create item without write scope",         "REQ", ["401"] + ["403"] * 4),
    ("G10", "API5", "Admin stats as writer",                   "REQ", ["401"] + ["403"] * 4),
    ("G11", "-",    "Admin stats as admin",                    "REQ", ["200"] * 5),
    ("G12", "API5", "Admin delete as reader",                  "REQ", ["401"] + ["403"] * 4),
    ("G13", "API5", "User orders with machine token",          "REQ", ["401"] + ["403"] * 4),
    ("G14", "-",    "Own orders (user1)",                      "REQ", ["200"] * 5),
    ("G15", "API9", "Internal reset route via gateway",        "REQ", ["403"] + ["404"] * 4),
    ("G16", "API9", "Actuator route via gateway",              "REQ", ["403"] + ["404"] * 4),
    ("G17", "API1", "Read another user's orders (info)",       "INFO", ["200", "200", "403", "200", "403"]),
    ("G18", "API3", "Extra fields owner/featured (info)",      "INFO", ["400", "201", "400", "201", "400"]),
    ("G19", "API4", "Burst over limit returns 429",            "REQ", ["429"] * 5),
]
NOT_ENFORCED = {("G17", "200"), ("G18", "201")}

# ---- pilot measurements (docs/pilot-decisions.md)
S1_BASELINE = dict(  # pilot 1, baseline, 1-minute steps of 100 req/s
    offered=list(range(100, 2001, 100)),
    p50=[0.56, 0.49, 0.48, 0.47, 0.46, 0.45, 0.45, 0.45, 0.46, 0.45, 0.49, 0.49, 0.49, 0.48, 0.47, 0.48, 0.48, 0.49, 0.49, 0.48],
    p95=[1.06, 0.97, 0.97, 0.97, 0.94, 0.92, 0.93, 0.93, 0.95, 0.97, 1.07, 1.12, 1.15, 1.16, 1.16, 1.13, 1.14, 1.20, 1.23, 1.20],
    p99=[1.48, 1.22, 1.16, 1.39, 1.14, 1.12, 1.13, 1.12, 1.22, 1.33, 1.52, 1.53, 1.63, 1.58, 1.59, 1.52, 1.57, 1.68, 1.99, 2.11])
CAPACITY = {  # target: (low, high, limit_reached, note)
    "baseline": (6000, 6000, False, "> 6,000 (not reached)"),
    "apigw": (2000, 2000, False, "> 2,000 (not tested further)"),
    "kong": (3250, 3750, True, "3,250-3,750 (CPU 96 %)"),
    "scg": (1700, 1700, True, "~1,700 (CPU 98 %)"),
}
S2_P95 = {  # three 5-minute blocks per target
    "baseline @1000": [0.94, 0.95, 0.95], "apigw @1000": [8.60, 8.58, 8.62], "kong @1000": [2.42, 2.18, 2.35],
    "scg @1000": [58.9, 54.2, 21.5], "scg @800": [3.32, 3.28, 3.08],
}
S3_ALLOWED = {"apigw": [96.6, 99.6, 100.1], "kong": [100.0, 100.0, 100.0], "scg": [100.0, 100.0, 100.0]}
S3_VUS = [1, 10, 100]


def security(out):
    n, m = len(CHECKS), len(CFGS)
    status = np.ones((n, m))
    fig, ax = plt.subplots(figsize=(8.6, 6.4))
    for i, (case, _, _, kind, res) in enumerate(CHECKS):
        for j, v in enumerate(res):
            status[i, j] = -1 if (case, v) in NOT_ENFORCED else 1
    ax.imshow(status, cmap=matplotlib.colors.ListedColormap(["#F7C1C1", "#C0DD97"]), vmin=-1, vmax=1, aspect="auto")
    for i, (case, _, _, _, res) in enumerate(CHECKS):
        for j, v in enumerate(res):
            ax.text(j, i, v, ha="center", va="center", fontsize=8)
    ax.axhline(15.5, c="white", lw=3); ax.axhline(17.5, c="white", lw=3)
    ax.set_xticks(range(m), [NAMES[c] for c in CFGS], rotation=20, ha="right")
    ax.set_yticks(range(n), [f"{c}  {o:<4}  {d}" for c, o, d, _, _ in CHECKS], fontsize=8)
    ax.grid(False)
    ax.set_title("Smoke and security checks per configuration\n"
                 "green = expected secure behaviour, red = not enforced; G17-G18 informational", fontsize=9)
    save(fig, out, "pilot_security_matrix.png")


def s1_baseline(out):
    d = S1_BASELINE
    fig, ax = plt.subplots(figsize=(6.4, 3.6))
    for k, ls in (("p50", ":"), ("p95", "-"), ("p99", "--")):
        ax.plot(d["offered"], d[k], ls=ls, marker="o", ms=3, c=COLORS["baseline"], label=k)
    ax.set(xlabel="Offered rate (requests/s)", ylabel="Response time (ms)", ylim=(0, 2.5),
           title="Pilot S1, no gateway: latency per step (100-2,000 req/s, 0 errors)")
    ax.legend(title="Percentile")
    save(fig, out, "pilot_s1_baseline.png")


def capacity(out):
    ts = list(CAPACITY)
    fig, ax = plt.subplots(figsize=(6.4, 3.8))
    for k, t in enumerate(ts):
        lo, hi, reached, note = CAPACITY[t]
        b = ax.bar(k, hi, color=COLORS[t], hatch=None if reached else "//", edgecolor="white")
        if hi > lo:
            ax.errorbar(k, (lo + hi) / 2, yerr=(hi - lo) / 2, c="black", capsize=4)
        ax.annotate(note, (k, hi), ha="center", va="bottom", fontsize=8, xytext=(0, 3), textcoords="offset points")
    ax.set_xticks(range(len(ts)), [NAMES[t] for t in ts])
    ax.set(ylabel="Maximum throughput (requests/s)", ylim=(0, 7000),
           title="Pilot S1 capacity (hatched = limit not reached in the tested range)")
    save(fig, out, "pilot_s1_capacity.png")


def s2(out):
    keys = list(S2_P95)
    fig, ax = plt.subplots(figsize=(6.4, 3.8))
    for k, key in enumerate(keys):
        t = key.split()[0]
        v = S2_P95[key]
        ax.scatter([k] * len(v), v, c=COLORS[t], marker=MARKERS[t], s=36, zorder=3)
        ax.plot([k - 0.25, k + 0.25], [np.median(v)] * 2, c="black", lw=1)
        cv = np.std(v, ddof=1) / np.mean(v) * 100
        ax.annotate(f"CV {cv:.0f} %", (k, max(v)), ha="center", va="bottom", fontsize=8,
                    xytext=(0, 4), textcoords="offset points")
    ax.set_yscale("log")
    ax.set_xticks(range(len(keys)), [f"{NAMES[k.split()[0]]}\n{k.split()[1]} req/s" for k in keys], fontsize=8)
    ax.set(ylabel="p95 response time (ms, log scale)",
           title="Pilot S2: p95 of three 5-minute blocks (line = median)")
    save(fig, out, "pilot_s2_p95.png")


def s3(out):
    fig, ax = plt.subplots(figsize=(6.4, 3.6))
    style = {"apigw": ("-", 2, 7), "kong": ("-", 5, 11), "scg": ("--", 1.5, 6)}   # Kong and SCG overlap at 100
    for t, v in S3_ALLOWED.items():
        ls, lw, ms = style[t]
        ax.plot(S3_VUS, v, ls=ls, lw=lw, ms=ms, marker=MARKERS[t], c=COLORS[t], label=NAMES[t], alpha=0.9)
    ax.axhline(100, ls="--", c="#A32D2D", lw=1, label="Configured limit (100 req/s)")
    ax.set_xscale("log"); ax.set_xticks(S3_VUS, [str(v) for v in S3_VUS])
    ax.set(xlabel="Concurrent clients (log scale)", ylabel="Allowed requests/s (not 429)", ylim=(94, 102),
           title="Pilot S3: allowed rate with 200 req/s offered (limit 100)")
    ax.annotate("1 client could not reach 200 req/s\n(~8 ms per request), so no throttling",
                (1, 96.6), xytext=(1.6, 95.0), fontsize=8, arrowprops={"arrowstyle": "->", "lw": 0.6})
    ax.legend(loc="lower right")
    save(fig, out, "pilot_s3_accuracy.png")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="figures_pilot")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    security(a.out); s1_baseline(a.out); capacity(a.out); s2(a.out); s3(a.out)
