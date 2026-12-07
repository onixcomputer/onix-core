# fleet-cockpit-status: one bounded snapshot of what needs attention.
#
# Usage: fleet-cockpit-status [--json]
#
# Every probe is local and cheap except Kiln and onix-deck, which run
# concurrently under hard timeouts and degrade to "unreachable"/"unavailable"
# instead of blocking. The JSON form feeds the Noctalia fleet-cockpit bar
# widget; the default form is a human summary for terminals.
#
# While the onix-flow shield is up, level is "shielded" instead of
# "attention" unless something is critical (a failed system unit or a
# critical deck card), and the widget stays calm.
#
# Thresholds (environment overrides):
#   FLEET_COCKPIT_DISK_PCT      alert when / or a ZFS pool is above this (80)
#   FLEET_COCKPIT_SWAP_MIB      alert when swap in use exceeds this (4096)
#   FLEET_COCKPIT_KILN_TIMEOUT  seconds allowed for the Kiln query (1)
#   FLEET_COCKPIT_DECK_TIMEOUT  seconds allowed for onix-deck --count (3)

disk_limit_pct="${FLEET_COCKPIT_DISK_PCT:-80}"
swap_limit_mib="${FLEET_COCKPIT_SWAP_MIB:-4096}"
kiln_timeout="${FLEET_COCKPIT_KILN_TIMEOUT:-1}"
deck_timeout="${FLEET_COCKPIT_DECK_TIMEOUT:-3}"
clipboard_unit="ssh-clipboard.service"
flow_state="${XDG_STATE_HOME:-$HOME/.local/state}/onix-flow/state.json"

format=text
case "${1:-}" in
  --json) format=json ;;
  "") ;;
  -h | --help)
    echo "usage: fleet-cockpit-status [--json]"
    exit 0
    ;;
  *)
    echo "usage: fleet-cockpit-status [--json]" >&2
    exit 2
    ;;
esac

scratch="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/fleet-cockpit.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# Kiln runs in the background while the local probes run.
kiln_bin="$(command -v kiln-fleet || true)"
if [ -n "$kiln_bin" ]; then
  timeout --kill-after=0.2 "$kiln_timeout" "$kiln_bin" status --format json \
    >"$scratch/kiln" 2>/dev/null &
  kiln_pid=$!
else
  kiln_pid=""
fi

# onix-deck (deck.nix) answers from its per-source cache, so this stays cheap.
if command -v onix-deck >/dev/null; then
  timeout --kill-after=0.2 "$deck_timeout" onix-deck --count --json >"$scratch/deck" 2>/dev/null &
  deck_pid=$!
else
  deck_pid=""
fi

failed_units() {
  # $@: extra systemctl arguments (empty for the system manager, --user).
  timeout 1 systemctl "$@" list-units --failed --plain --no-legend --no-pager 2>/dev/null |
    awk '{ print $1 }'
}
failed_units >"$scratch/failed-system" || true
failed_units --user >"$scratch/failed-user" || true

clipboard_state="$(timeout 1 systemctl --user is-active "$clipboard_unit" 2>/dev/null || true)"
if [ -z "$clipboard_state" ] ||
  [ "$(timeout 1 systemctl --user show -P LoadState "$clipboard_unit" 2>/dev/null)" = not-found ]; then
  clipboard_state=absent
fi

swap_used_mib="$(awk '
  /^SwapTotal:/ { total = $2 }
  /^SwapFree:/ { free = $2 }
  END { printf "%d", (total - free) / 1024 }
' /proc/meminfo)"

root_used_pct="$(df -P / 2>/dev/null | awk 'NR == 2 { sub(/%/, "", $5); print $5 }')"

zpool_bin="$(command -v zpool || true)"
if [ -z "$zpool_bin" ] && [ -x /run/current-system/sw/bin/zpool ]; then
  zpool_bin=/run/current-system/sw/bin/zpool
fi
if [ -n "$zpool_bin" ]; then
  timeout 1 "$zpool_bin" list -H -p -o name,capacity 2>/dev/null >"$scratch/zpools" || true
fi
touch "$scratch/zpools"

if [ -n "$kiln_pid" ]; then
  wait "$kiln_pid" 2>/dev/null || true
fi
kiln_json='{"reachable":false}'
if [ -s "$scratch/kiln" ] && jq -e 'type == "object"' "$scratch/kiln" >/dev/null 2>&1; then
  kiln_json="$(jq -c '{
    reachable: true,
    machine: (.machine // null),
    open_decisions: (.open_decisions // 0),
    claims: (.claims // 0),
    ready_work: (.ready_work // 0),
    attempts: (.attempts // 0)
  }' "$scratch/kiln")"
elif [ -z "$kiln_bin" ]; then
  kiln_json='{"reachable":false,"reason":"kiln-fleet not installed"}'
fi

if [ -n "$deck_pid" ]; then
  wait "$deck_pid" 2>/dev/null || true
fi
deck_json='{"available":false,"count":0,"critical":0,"warn":0,"info":0}'
if [ -s "$scratch/deck" ] && jq -e '.count | type == "number"' "$scratch/deck" >/dev/null 2>&1; then
  deck_json="$(jq -c '{available: true, count, critical: (.critical // 0), warn: (.warn // 0), info: (.info // 0)}' "$scratch/deck")"
fi

# An elapsed shield reads as off even when its auto-off timer never ran.
flow_json='{"active":false,"since":null,"until":null}'
if [ -s "$flow_state" ] && jq -e 'type == "object"' "$flow_state" >/dev/null 2>&1; then
  flow_json="$(jq -c --argjson now "$(date +%s)" '{
    active: (.active == true and (.until == null or ((.until | fromdateiso8601? // 0) > $now))),
    since: (.since // null),
    until: (.until // null)
  }' "$flow_state")"
fi

report="$(
  jq -n -c \
    --rawfile failed_system "$scratch/failed-system" \
    --rawfile failed_user "$scratch/failed-user" \
    --rawfile zpools "$scratch/zpools" \
    --arg clipboard "$clipboard_state" \
    --argjson swap_used_mib "${swap_used_mib:-0}" \
    --arg root_used_pct "${root_used_pct:-}" \
    --argjson disk_limit "$disk_limit_pct" \
    --argjson swap_limit "$swap_limit_mib" \
    --argjson kiln "$kiln_json" \
    --argjson deck "$deck_json" \
    --argjson flow "$flow_json" '
    def lines: split("\n") | map(select(length > 0));
    ($failed_system | lines) as $system
    | ($failed_user | lines) as $user
    | ($zpools | lines | map(split("\t") | {name: .[0], capacity_pct: (.[1] | tonumber? // 0)})) as $pools
    | ($root_used_pct | tonumber? // null) as $root
    | [
        (if ($system | length) > 0 then "\($system | length) failed system unit(s): \($system | join(", "))" else empty end),
        (if ($user | length) > 0 then "\($user | length) failed user unit(s): \($user | join(", "))" else empty end),
        (if $root != null and $root > $disk_limit then "/ is \($root)% full" else empty end),
        ($pools[] | select(.capacity_pct > $disk_limit) | "ZFS pool \(.name) is \(.capacity_pct)% full"),
        (if $swap_used_mib > $swap_limit then "swap holds \($swap_used_mib) MiB" else empty end),
        (if $clipboard == "failed" then "ssh-clipboard has failed" else empty end),
        # The deck already carries open Kiln decisions; count them once.
        (if $deck.available then
           (if $deck.count > 0 then "\($deck.count) card(s) waiting in onix-deck" else empty end)
         elif ($kiln.open_decisions // 0) > 0 then "\($kiln.open_decisions) Kiln decision(s) waiting for you"
         else empty end)
      ] as $alerts
    | (($system | length) > 0 or $deck.critical > 0) as $critical
    | {
        level: (if ($alerts | length) == 0 then "ok"
                elif $flow.active and ($critical | not) then "shielded"
                else "attention" end),
        alerts: $alerts,
        critical: $critical,
        flow_shield: $flow,
        deck_count: (if $deck.available then $deck.count else null end),
        deck: $deck,
        failed_units: {system: $system, user: $user},
        swap_used_mib: $swap_used_mib,
        root_used_pct: $root,
        zpools: $pools,
        ssh_clipboard: $clipboard,
        kiln: $kiln
      }'
)"

if [ "$format" = json ]; then
  printf '%s\n' "$report"
else
  jq -r '
    (if .level == "ok" then "OK: nothing needs attention"
     elif .level == "shielded" then "SHIELDED: flow shield holds \(.alerts | length) non-critical alert(s)"
     else "ATTENTION:" end),
    (.alerts[] | "  - " + .),
    (if .flow_shield.active then "flow shield on since \(.flow_shield.since)" + (if .flow_shield.until then " until \(.flow_shield.until)" else "" end) else "flow shield off" end),
    (if .deck_count == null then "onix-deck unavailable" else "onix-deck \(.deck_count) card(s), \(.deck.critical) critical" end),
    "swap \(.swap_used_mib) MiB, / \(.root_used_pct // "?")%"
      + (if (.zpools | length) > 0 then ", " + (.zpools | map("\(.name) \(.capacity_pct)%") | join(", ")) else "" end),
    "ssh-clipboard \(.ssh_clipboard)",
    (if .kiln.reachable
      then "kiln \(.kiln.machine // "?"): \(.kiln.claims) claims, \(.kiln.open_decisions) open decisions, \(.kiln.ready_work) ready, \(.kiln.attempts) attempts"
      else "kiln unreachable" + (if .kiln.reason then " (\(.kiln.reason))" else "" end) end)
  ' <<<"$report"
fi
