#!/usr/bin/env bash
# Run cohort campaign selections in order (Aspen R6). Each register-checker campaign starts from a
# full three-member wipe (reset-cohort.sh); membership-probes and operator-recovery run on the
# cohort as it is. stale-epoch-replay starts from a wipe that brings molten-vm-bd1 up first, and
# majority-stop-leader-survivor from one that brings molten-vm-a3-1, the member the majority stop
# keeps, up first.
# Usage: campaigns.sh <selection-name>...
set -u
here=/home/brittonr/.local/state/molten-r6
mkdir -p "$here/evidence/runs"
index=$(find "$here/evidence/runs/resets" -name '*.jsonl' 2>/dev/null | wc -l)
for name in "$@"; do
  case "$name" in
    membership-probes|operator-recovery) ;;
    stale-epoch-replay)
      index=$((index + 1))
      LEADER_FIRST=1 "$here/reset-cohort.sh" "r6-$(printf %02d "$index")-before-$name" > /dev/null || { echo "$name: reset failed" >&2; exit 1; }
      ;;
    majority-stop-leader-survivor)
      index=$((index + 1))
      LEADER_FIRST=3 "$here/reset-cohort.sh" "r6-$(printf %02d "$index")-before-$name" > /dev/null || { echo "$name: reset failed" >&2; exit 1; }
      ;;
    *)
      index=$((index + 1))
      "$here/reset-cohort.sh" "r6-$(printf %02d "$index")-before-$name" > /dev/null || { echo "$name: reset failed" >&2; exit 1; }
      ;;
  esac
  "$here/run-campaign.sh" "$name"
done
