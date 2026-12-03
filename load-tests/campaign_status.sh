#!/usr/bin/env bash
# Progress of the measurement campaign:  ~/load-tests/campaign_status.sh
STATE="$HOME/campaign"; LOG="$HOME/results/run-log.csv"
echo "== State: $(cat "$STATE/current" 2>/dev/null || echo 'not started')"
if pgrep -f "campaign_phase[12].sh" >/dev/null; then echo "== Running: YES (pid $(pgrep -f 'campaign_phase[12].sh' | head -1))"
else echo "== Running: no"; fi
echo; echo "== Progress"; tail -8 "$STATE/progress.txt" 2>/dev/null
echo; echo "== Runs finished per campaign (planned: s2 40, s1 15, s1aws 5, s1awsext 3, s3 75)"
[[ -f "$LOG" ]] && awk -F, 'NR>1 && $2 ~ /^final_/ {n[$2]++; if ($10!=0 && $10!=99) bad[$2]++}
  END {for (c in n) printf "  %-32s %3d runs  %s\n", c, n[c], (bad[c] ? bad[c] " with k6 errors" : "")}' "$LOG" | sort
echo; echo "== Current output"
for f in "$STATE"/phase2.log "$STATE"/phase1.log; do [[ -f "$f" ]] && { tail -4 "$f"; break; }; done
