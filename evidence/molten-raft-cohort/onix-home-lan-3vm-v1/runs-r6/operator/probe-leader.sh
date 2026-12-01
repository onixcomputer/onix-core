#!/usr/bin/env bash
# Ask every cohort member, with an unchallenged probe, for its Raft term and the leader it observes.
# Usage: probe-leader.sh  (prints one line per member: name term leader)
set -u
. /home/brittonr/.local/state/molten-r6/env.sh
cohort=${COHORT:-$cohort_default}
run=$(jq -r .run_id "$cohort")
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
for m in molten-vm-bd1:172.16.0.21 molten-vm-a1-1:172.16.1.21 molten-vm-a3-1:172.16.2.21; do
  g=${m%%:*}; a=${m#*:}
  jq -n --arg ep "$a:7500" --arg run "$run" --slurpfile w "$cohort" \
    '{schema:"onixos.live-client.v1", phase:"probe", run_id:$run, endpoint:$ep, deadline_ms:5000, profile:$w[0].workload}' > "$d/req.json"
  "$binding/bin/molten" reliability adapter --request "$d/req.json" --response "$d/resp.json" \
    --authority-root "/run/user/1555/molten-controller/authority/$g" --client-key /run/user/1555/molten-controller/client.key >/dev/null 2>&1
  echo "$g $(jq -r '[.outcome, (.fence_term // "-"), (.leader_id // "-"), (.diagnostic // "")] | @tsv' "$d/resp.json" 2>/dev/null)"
done
