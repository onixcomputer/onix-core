#!/usr/bin/env bash
# Run one live cohort campaign selection into runs/<run_id> and print its summary (Aspen R6).
# Usage: run-campaign.sh <selection-name> [<selections-dir>]
set -u
name=$1
selections=${2:-/home/brittonr/.local/state/worktrees/onixcomputer/onix-core/molten-cohort-on-main/evidence/molten-raft-cohort/onix-home-lan-3vm-v1/campaigns/selections}
. /home/brittonr/.local/state/molten-r6/env.sh
molten=$binding/bin/molten
runs=/home/brittonr/.local/state/molten-r6/evidence/runs
run_id=$(jq -er .run_id "$selections/$name.json") || exit 2
out=$runs/$run_id
if [ -e "$out" ]; then
  echo "run directory exists: $out" >&2
  exit 2
fi
mkdir -p "$runs"
started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
"$molten" reliability campaign --config "$selections/$name.json" --out "$out" > "$out.log" 2>&1
status=$?
finished=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "$run_id exit=$status started=$started finished=$finished"
if [ -f "$out/summary.json" ]; then
  jq -c '{run_id, mode, classification, checker_verdict, issues}' "$out/summary.json"
else
  tail -5 "$out.log"
fi
exit "$status"
