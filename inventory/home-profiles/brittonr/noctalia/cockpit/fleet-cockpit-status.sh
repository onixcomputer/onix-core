# fleet-cockpit-status: one bounded snapshot of what needs attention.
#
# Usage: fleet-cockpit-status [--json]
#
# Every probe is local and cheap except Kiln, which runs concurrently under a
# hard timeout and degrades to "unreachable" instead of blocking. The JSON
# form feeds the Noctalia fleet-cockpit bar widget; the default form is a
# human summary for terminals.
#
# Thresholds (environment overrides):
#   FLEET_COCKPIT_DISK_PCT      alert when / or a ZFS pool is above this (80)
#   FLEET_COCKPIT_SWAP_MIB      alert when swap in use exceeds this (4096)
#   FLEET_COCKPIT_KILN_TIMEOUT  seconds allowed for the Kiln query (1)

disk_limit_pct="${FLEET_COCKPIT_DISK_PCT:-80}"
swap_limit_mib="${FLEET_COCKPIT_SWAP_MIB:-4096}"
kiln_timeout="${FLEET_COCKPIT_KILN_TIMEOUT:-1}"
clipboard_unit="ssh-clipboard.service"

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
    --argjson kiln "$kiln_json" '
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
        (if ($kiln.open_decisions // 0) > 0 then "\($kiln.open_decisions) Kiln decision(s) waiting for you" else empty end)
      ] as $alerts
    | {
        level: (if ($alerts | length) > 0 then "attention" else "ok" end),
        alerts: $alerts,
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
    (if .level == "ok" then "OK: nothing needs attention" else "ATTENTION:" end),
    (.alerts[] | "  - " + .),
    "swap \(.swap_used_mib) MiB, / \(.root_used_pct // "?")%"
      + (if (.zpools | length) > 0 then ", " + (.zpools | map("\(.name) \(.capacity_pct)%") | join(", ")) else "" end),
    "ssh-clipboard \(.ssh_clipboard)",
    (if .kiln.reachable
      then "kiln \(.kiln.machine // "?"): \(.kiln.claims) claims, \(.kiln.open_decisions) open decisions, \(.kiln.ready_work) ready, \(.kiln.attempts) attempts"
      else "kiln unreachable" + (if .kiln.reason then " (\(.kiln.reason))" else "" end) end)
  ' <<<"$report"
fi
