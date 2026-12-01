#!/usr/bin/env bash
# Operator reset of the cohort's coordination state before a register-checker campaign (Aspen R6):
# a fresh incarnation of all three members together (never a subset, which would be disk loss),
# then fresh controller grants. Records every step in runs/resets/<label>.jsonl.
# Usage: [LEADER_FIRST=<n>] reset-cohort.sh <label>
#   LEADER_FIRST=<n> starts the n-th member's coordination (cohort order, 1 = molten-vm-bd1,
#   3 = molten-vm-a3-1) alone first, so that it leads.
set -u
label=$1
state=/home/brittonr/.local/state/molten-r6
record=$state/evidence/runs/resets/$label.jsonl
[ -e "$record" ] && { echo "reset record exists: $record" >&2; exit 2; }
mkdir -p "$(dirname "$record")"
guests=(172.16.0.21 172.16.1.21 172.16.2.21)
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=5)
. /home/brittonr/.local/state/molten-r6/env.sh
molten=$binding/bin/molten
# The deployed cohort document; COHORT names another one (the snapshot catch-up workload's).
cohort=${COHORT:-$cohort_default}
controller=/run/user/1555/molten-controller

note() { jq -nc --arg at "$(date -u +%Y-%m-%dT%H:%M:%S.%3NZ)" --arg step "$1" --arg detail "$2" '{at: $at, step: $step, detail: $detail}' >> "$record"; echo "$1: $2"; }
on_all() { for g in "${guests[@]}"; do ssh "${ssh_opts[@]}" "root@$g" "$1" 2>&1 | sed "s/^/$g: /"; done; }
status_ready='M=$(systemctl show molten-coordination -p ExecStart --value | grep -o -E "/nix/store/[^ ;]+/bin/molten" | head -1); sudo -u molten $M reliability service status --state-root /var/lib/molten 2>/dev/null | tail -1'

note pre "$(on_all 'echo units=$(systemctl is-active molten molten-coordination-authority molten-coordination molten-coordination-renew.timer | paste -sd,) redb_bytes=$(stat -c %s /var/lib/molten/ledger/coordination/fabric-durability.redb 2>/dev/null || echo absent)' | tr '\n' ';')"
note stop-timer "$(on_all 'systemctl stop molten-coordination-renew.timer && echo stopped' | tr '\n' ';')"
note stop-coordination "$(on_all 'systemctl stop molten-coordination && echo stopped' | tr '\n' ';')"
# A stop whose host exited on a torn coordination-stop.json read leaves the unit `failed`, not
# `inactive` (Aspen R3 race, 2026-12-01); either way no coordination process runs. Record the state
# and clear the failure before the wipe.
stopped=$(on_all 'systemctl is-active molten-coordination' | tee /dev/stderr | grep -c -E ': (inactive|failed)$')
if [ "$stopped" != 3 ]; then
  note abort "coordination still running on $((3 - stopped)) member(s); nothing deleted"
  exit 1
fi
note clear-failed "$(on_all 'echo state=$(systemctl is-active molten-coordination); systemctl reset-failed molten-coordination 2>/dev/null; echo cleared' | tr '\n' ';')"
note wipe "$(on_all 'sudo -u molten rm -rf /var/lib/molten/ledger/coordination/fabric-durability.redb /var/lib/molten/ledger/coordination/snapshots && echo removed' | tr '\n' ';')"
note restart-authority "$(on_all 'systemctl restart molten-coordination-authority && echo restarted' | tr '\n' ';')"
if [ -n "${LEADER_FIRST:-}" ]; then
  first=${guests[$((LEADER_FIRST - 1))]}
  note start-first "$(ssh "${ssh_opts[@]}" "root@$first" 'systemctl start molten-coordination && echo started' 2>&1 | sed "s/^/$first: /")"
  sleep 8
fi
note start-coordination "$(on_all 'systemctl start molten-coordination && systemctl start molten-coordination-renew.timer && echo started' | tr '\n' ';')"

# Fresh controller grants: provision refuses to replace an installed authority.
rm -rf "$controller/lowered" "$controller/authority"
mkdir -p -m 0700 "$controller/lowered" "$controller/authority"
"$molten" reliability live-authority --cohort "$cohort" --keys "$controller/keys" --controller --out "$controller/lowered" >/dev/null
for g in molten-vm-bd1 molten-vm-a1-1 molten-vm-a3-1; do
  l=$controller/lowered/$g
  "$molten" reliability provision --state-root "$controller/authority/$g" --operator-key "$l/operator-key.json" \
    --policy "$l/policy.json" --grant "$l/grant.json" --probe-key "$l/probe-key.json" >/dev/null
done
note controller-grants "re-derived for molten-vm-bd1 molten-vm-a1-1 molten-vm-a3-1"

ready=0
for attempt in $(seq 1 24); do
  ready=$(on_all "$status_ready | jq -r '.state.ready // false'" | grep -c ': true$')
  [ "$ready" = 3 ] && break
  sleep 5
done
note post "$(on_all "echo ready=\$($status_ready | jq -c '{ready: .state.ready, generation: .state.generation, membership: .state.membership_ref}') redb_bytes=\$(stat -c %s /var/lib/molten/ledger/coordination/fabric-durability.redb 2>/dev/null || echo absent)" | tr '\n' ';')"
[ "$ready" = 3 ] || { echo "not all members ready ($ready/3)" >&2; exit 1; }
