#!/usr/bin/env bash
# Summarize an R6 resource soak and copy its run into the onix-core R6 record (uncommitted).
# Usage: collect-soak.sh [run_id]   (default r6-20261201-resource-soak; the rerun is
# r6-20261201-resource-soak-2). Run after the soak's user service has finished. Claim
# `onixcomputer/onix-core evidence/molten-raft-cohort` before committing.
set -u
state=/home/brittonr/.local/state/molten-r6
record=/home/brittonr/.local/state/worktrees/onixcomputer/onix-core/molten-cohort-on-main/evidence/molten-raft-cohort/onix-home-lan-3vm-v1/runs-r6
run_id=${1:-r6-20261201-resource-soak}
run=$state/evidence/runs/$run_id
systemctl --user status molten-r6-resource-soak.service molten-r6-resource-soak-2.service --no-pager 2>&1 | grep -E "●|○|Active:"
if [ ! -f "$run/summary.json" ]; then
  echo "no soak summary yet: $run/summary.json" >&2
  tail -5 "$state/evidence/runs/soak-campaign.log" 2>/dev/null
  exit 1
fi
jq -c '{run_id, classification, checker_verdict, issues}' "$run/summary.json"
cp -a "$run" "$record/"
for f in "$state/evidence/runs/$run_id.log" "$state/evidence/runs/soak-campaign.log" "$state/evidence/runs/soak-rerun.log"; do
  [ -f "$f" ] && cp -p "$f" "$record/"
done
cp -p "$state/evidence/runs/resets/"*resource-soak*.jsonl "$record/resets/" 2>/dev/null
git -C "$record" status --short -- . | head
