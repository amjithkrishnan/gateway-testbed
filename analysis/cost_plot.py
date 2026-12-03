#!/usr/bin/env python3
"""Monthly cost model of the three gateways at steady traffic (Table 9 of the report).

Assumptions (eu-west-1, November 2026 bill):
  AWS API Gateway  REST API US$3.50 per million requests + ~US$8/month private (VPC) endpoint
  Self-hosted      c5.large US$70/month; at least 2 servers; each server used to at most 50 %
                   of its measured S1 capacity (Kong 3,500 -> 1,750; SCG 1,500 -> 750 req/s)
  Staff time       optional 4 h/month at US$50/h for each self-hosted gateway
Usage:  python cost_plot.py [--out figures]
"""
import argparse, math, os
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from plots import COLORS, NAMES, save

SEC_PER_MONTH = 730 * 3600
def aws(r): return r * SEC_PER_MONTH / 1e6 * 3.50 + 8
def selfhosted(r, per_server): return 70 * max(2, math.ceil(r / per_server))
def kong(r): return selfhosted(r, 1750)
def scg(r): return selfhosted(r, 750)
STAFF = 4 * 50

def breakeven(f, g, lo=0.1, hi=1000):
    for _ in range(100):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if f(mid) < g(mid) else (lo, mid)
    return lo

def main(out):
    r = np.logspace(0, np.log10(5000), 400)
    fig, ax = plt.subplots(figsize=(7.0, 4.0))
    ax.plot(r, [aws(x) for x in r], c=COLORS["apigw"], lw=2, label=NAMES["apigw"])
    ax.step(r, [kong(x) for x in r], where="post", c=COLORS["kong"], lw=2, label=NAMES["kong"])
    ax.step(r, [scg(x) for x in r], where="post", c=COLORS["scg"], lw=2, ls="--", label=NAMES["scg"])
    ax.plot(r, [kong(x) + STAFF for x in r], c=COLORS["kong"], lw=1, ls=":", label="Kong OSS + 4 h staff/month")
    b1 = breakeven(aws, kong); b2 = breakeven(aws, lambda x: kong(x) + STAFF)
    for b, txt in ((b1, f"break-even ~{b1:.0f} req/s"), (b2, f"with staff time ~{b2:.0f} req/s")):
        ax.axvline(b, c="grey", lw=0.8, ls="--")
        ax.annotate(txt, (b, aws(b)), xytext=(6, -14 if b == b1 else 8), textcoords="offset points", fontsize=8)
    ax.set_xscale("log"); ax.set_yscale("log")
    ax.set(xlabel="Steady traffic (requests/s, log scale)", ylabel="Monthly cost (US$, log scale)",
           title="Monthly infrastructure cost against steady traffic")
    ax.legend(loc="upper left", fontsize=8)
    save(fig, out, "fig_cost_breakeven.png")
    print(f"break-even AWS vs Kong: {b1:.1f} req/s; with staff time: {b2:.1f} req/s")

if __name__ == "__main__":
    ap = argparse.ArgumentParser(); ap.add_argument("--out", default="figures"); a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True); main(a.out)
