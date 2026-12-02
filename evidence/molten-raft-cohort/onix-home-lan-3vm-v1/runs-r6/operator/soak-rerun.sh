#!/usr/bin/env bash
# Run the R6 resource soak rerun (r6-20261201-resource-soak-2, 30 s sampling gap bound) only when the
# first soak (r6-20261201-resource-soak) has finished without coming back bounded-live-valid.
# The selection is a copy of onix-core 44e5c273's `selections/resource-soak-2.json` in
# `selections/`, so a pruned onix-core worktree cannot remove it.
# Started by the user timer molten-r6-resource-soak-2 at 2026-12-02 12:05Z, after the 12:00 renewal.
set -u
state=/home/brittonr/.local/state/molten-r6
first=$state/evidence/runs/r6-20261201-resource-soak/summary.json
log=$state/evidence/runs/soak-rerun.log
exec >> "$log" 2>&1
echo "soak rerun check at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
if systemctl --user is-active --quiet molten-r6-resource-soak.service; then
  echo "the first soak is still running; no rerun"
  exit 0
fi
if [ -f "$first" ] && [ "$(jq -r .classification "$first")" = bounded-live-valid ]; then
  echo "the first soak is bounded-live-valid; no rerun"
  exit 0
fi
echo "first soak: $(jq -c '{classification, issues}' "$first" 2>/dev/null || echo 'no summary')"
n=$(find "$state/evidence/runs/resets" -name '*.jsonl' | wc -l)
"$state/reset-cohort.sh" "r6-$(printf %02d $((n + 1)))-before-resource-soak-2" > /dev/null || { echo "reset failed"; exit 1; }
"$state/run-campaign.sh" resource-soak-2 "$state/selections"
echo "soak rerun finished at $(date -u +%Y-%m-%dT%H:%M:%SZ) exit=$?"
