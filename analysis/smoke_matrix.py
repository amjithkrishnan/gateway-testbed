#!/usr/bin/env python3
"""Build the security comparison matrix from smoke-test CSVs (Phase 9).

Usage:
    python3 smoke_matrix.py <folder-with-smoke_*.csv>

Each smoke_<label>_<timestamp>.csv (written by scripts/smoke-gateway.sh) becomes one column;
the newest file per label wins. Writes security_matrix.csv and prints the table:
one row per check (G01..G19) with the HTTP status each configuration returned.
Standard library only.
"""
import csv
import glob
import os
import re
import sys

OWASP = {  # check -> OWASP API Security Top 10 (2023) category
    "G01": "API9", "G02": "API2", "G03": "API2", "G04": "API2", "G05": "API2", "G06": "API2",
    "G07": "API2", "G08": "API2", "G09": "API5", "G10": "API5", "G11": "API5", "G12": "API5",
    "G13": "API5", "G14": "API1", "G15": "API9", "G16": "API9", "G17": "API1", "G18": "API3",
    "G19": "API4",
}
ORDER = ["apigw", "kong", "kong-hardened", "scg", "scg-hardened"]


def main(folder):
    latest = {}
    for path in glob.glob(os.path.join(folder, "smoke_*.csv")):
        m = re.match(r"smoke_(.+)_(\d{8}-\d{6})\.csv$", os.path.basename(path))
        if m and (m.group(1) not in latest or m.group(2) > latest[m.group(1)][0]):
            latest[m.group(1)] = (m.group(2), path)
    if not latest:
        print("no smoke_*.csv files in", folder); return 1

    labels = sorted(latest, key=lambda l: (ORDER.index(l) if l in ORDER else 99, l))
    table, desc, expected = {}, {}, {}
    for label in labels:
        with open(latest[label][1], newline="") as f:
            for r in csv.DictReader(f):
                table.setdefault(r["case"], {})[label] = (r["got"], r["result"])
                desc[r["case"]] = r["description"]
                expected[r["case"]] = r["expected"]

    rows = []
    for case in sorted(table):
        row = {"case": case, "owasp": OWASP.get(case, ""), "check": desc[case], "expected": expected[case]}
        for label in labels:
            got, res = table[case].get(label, ("", ""))
            row[label] = f"{got} {'✓' if res == 'PASS' or (res == 'INFO' and re.fullmatch(expected[case], got)) else ('✗' if res else '')}".strip()
        rows.append(row)

    with open("security_matrix.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["case", "owasp", "check", "expected"] + labels)
        w.writeheader(); w.writerows(rows)

    width = 50
    print(f"{'case':<5}{'OWASP':<6}{'check':<{width}}" + "".join(f"{l:>15}" for l in labels))
    for r in rows:
        print(f"{r['case']:<5}{r['owasp']:<6}{r['check'][:width - 1]:<{width}}" + "".join(f"{r[l]:>15}" for l in labels))
    print("\n✓ = expected secure behaviour, ✗ = control not enforced.  Wrote security_matrix.csv")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__); sys.exit(2)
    sys.exit(main(sys.argv[1]))
