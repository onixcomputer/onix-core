# shellcheck shell=bash
# fleet-cockpit-macos: britton-air's twin of aspen3's fleet-cockpit-status.
#
# Usage: fleet-cockpit-macos [--json]
#
# One bounded (well under a second) snapshot of what needs attention:
#   - Flow Shield            $XDG_STATE_HOME/onix-flow/state.json
#   - pending Decision Cards onix-deck-pending-macos (valid, unarchived,
#                            unsnoozed cards under $XDG_STATE_HOME/onix-deck)
#   - open Kiln decisions    GET $KILN_FLEET_SERVER/v1/decisions, 1 s cap
#   - onix-doctor warnings   the cached `onix-doctor --json` report; a stale
#                            cache is refreshed in the background, so the
#                            doctor's network checks never delay the bar
#   - power and the offload default (`onix-offload --status --json`)
#   - the focused AeroSpace workspace
#
# The JSON form feeds the sketchybar cockpit item; the default form is a human
# summary. Levels: critical (a critical card or a failed doctor check, even
# under Flow Shield, as on aspen3), shield (Flow Shield on, nothing critical:
# no badge), attention, ok.
#
# Environment:
#   KILN_FLEET_SERVER            Kiln base URL (http://100.110.43.11:8095)
#   FLEET_COCKPIT_KILN_TIMEOUT   seconds allowed for the Kiln query (1)
#   FLEET_COCKPIT_DOCTOR_TTL     seconds a cached doctor report stays fresh (120)
#
# r[impl onix.britton-air.twin-hud]

kiln_url="${KILN_FLEET_SERVER:-http://100.110.43.11:8095}"
kiln_timeout="${FLEET_COCKPIT_KILN_TIMEOUT:-1}"
doctor_ttl="${FLEET_COCKPIT_DOCTOR_TTL:-120}"
state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
cache_home="${XDG_CACHE_HOME:-$HOME/.cache}"
flow_file="$state_home/onix-flow/state.json"
doctor_cache="$cache_home/onix-hud/doctor.json"

format=text
case "${1:-}" in
--json) format=json ;;
"") ;;
-h | --help)
  echo "usage: fleet-cockpit-macos [--json]"
  exit 0
  ;;
*)
  echo "usage: fleet-cockpit-macos [--json]" >&2
  exit 2
  ;;
esac

scratch="$(mktemp -d "${TMPDIR:-/tmp}/fleet-cockpit-macos.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# Kiln runs in the background while the local probes run.
curl -sS --max-time "$kiln_timeout" -o "$scratch/kiln" -w '%{http_code}' \
  "$kiln_url/v1/decisions" >"$scratch/kiln-code" 2>/dev/null &
kiln_pid=$!

# --- onix-doctor, cached -----------------------------------------------------

doctor_bin="$(command -v onix-doctor || true)"
refresh_doctor() {
  local lock="$doctor_cache.lock"
  mkdir -p "${doctor_cache%/*}"
  # A refresh killed mid-run leaves its lock behind; expire it after 5 min.
  find "$lock" -maxdepth 0 -mmin +5 -exec rmdir {} \; 2>/dev/null || true
  mkdir "$lock" 2>/dev/null || return 0
  (
    tmp="$doctor_cache.$$"
    "$doctor_bin" --json >"$tmp" 2>/dev/null || true
    if jq -e 'type == "object" and has("checks")' "$tmp" >/dev/null 2>&1; then
      mv -f "$tmp" "$doctor_cache"
    fi
    rm -f "$tmp"
    rmdir "$lock"
  ) </dev/null >/dev/null 2>&1 &
}

doctor_age=-1
if [ -s "$doctor_cache" ]; then
  doctor_age=$(($(date +%s) - $(stat -c %Y "$doctor_cache" 2>/dev/null || date +%s)))
fi
if [ -n "$doctor_bin" ] && { [ "$doctor_age" -lt 0 ] || [ "$doctor_age" -gt "$doctor_ttl" ]; }; then
  refresh_doctor
fi
doctor_json='{"status":"unknown","checks":[]}'
if [ -s "$doctor_cache" ] && jq -e 'type == "object"' "$doctor_cache" >/dev/null 2>&1; then
  doctor_json=$(jq -c '{status: (.status // "unknown"), checks: (.checks // [])}' "$doctor_cache")
elif [ -z "$doctor_bin" ]; then
  doctor_json='{"status":"unavailable","checks":[]}'
fi

# --- Flow Shield and Decision Cards -----------------------------------------

# shellcheck disable=SC2016
epoch_def='
  def epoch:
    if type != "string" then null
    else (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2})[Tt ](?<t>[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>[Zz]|[+-][0-9]{2}:?[0-9]{2})?$") // null)
      | if . == null then null
        else (try ((.d + "T" + .t + "Z") | fromdateiso8601) catch null) as $local
          | if $local == null then null
            elif .z == null or .z == "Z" or .z == "z" then $local
            else (.z | sub(":"; "")) as $z
              | ($z[0:1] | if . == "-" then -1 else 1 end) as $sign
              | $local - $sign * (($z[1:3] | tonumber) * 3600 + ($z[3:5] | tonumber) * 60)
            end
        end
    end;'

flow_json='{"active":false,"since":null,"until":null,"reason":null}'
if [ -s "$flow_file" ] && jq -e 'type == "object"' "$flow_file" >/dev/null 2>&1; then
  flow_json=$(jq -c "$epoch_def"'
    (.until | epoch) as $until
    | {
        active: ((.active == true) and ($until == null or $until > now)),
        since: (.since // null),
        until: (.until // null),
        reason: (.reason // null)
      }' "$flow_file")
fi

# The same pending view onix-deck has: valid v1 cards only, deduplicated, and
# neither archived nor snoozed. Fall back to the sibling script when invoked
# directly from a source checkout without Nix PATH wrappers.
deck_pending() {
  if command -v onix-deck-pending-macos >/dev/null 2>&1; then
    onix-deck-pending-macos
  elif [ -n "${BASH_SOURCE[0]:-}" ] && [ -r "${BASH_SOURCE[0]%/*}/onix-deck-pending-macos.sh" ]; then
    bash "${BASH_SOURCE[0]%/*}/onix-deck-pending-macos.sh"
  else
    return 1
  fi
}
deck_json=$(deck_pending 2>/dev/null || true)
if ! jq -e 'type == "object" and (.cards | type == "array")' >/dev/null 2>&1 <<<"$deck_json"; then
  deck_json='{"total":0,"critical":0,"snoozed":0,"invalid":0,"cards":[]}'
fi

# --- Power and workspace -------------------------------------------------------

power_json='{"source":"unknown","percent":null,"offload":"local"}'
if command -v onix-offload >/dev/null 2>&1; then
  power_json=$(onix-offload --status --json 2>/dev/null || echo "$power_json")
elif [ -n "${BASH_SOURCE[0]:-}" ] && [ -r "${BASH_SOURCE[0]%/*}/onix-offload.sh" ]; then
  power_json=$(bash "${BASH_SOURCE[0]%/*}/onix-offload.sh" --status --json 2>/dev/null || echo "$power_json")
fi

workspace=""
if command -v omniwmctl >/dev/null 2>&1; then
  workspace=$(timeout 0.5 omniwmctl query active-workspace --json 2>/dev/null |
    jq -r '(.result.payload // .result // .).workspace | (.displayName // .rawName // "")' 2>/dev/null |
    head -n 1 || true)
fi

# --- Kiln --------------------------------------------------------------------

wait "$kiln_pid" 2>/dev/null || true
kiln_code=$(cat "$scratch/kiln-code" 2>/dev/null || true)
kiln_json="$(jq -n -c --arg code "${kiln_code:-000}" '{reachable: false, reason: (if $code == "000" then "unreachable" else "HTTP \($code)" end)}')"
if [ "$kiln_code" = 200 ] && jq -e 'type == "object"' "$scratch/kiln" >/dev/null 2>&1; then
  kiln_json="$(jq -c '
    (.decisions // [])
    | (if type == "object" then to_entries | map(.value) else . end)
    | map(select((.answer // null) == null and (.closed_ms // null) == null))
    | {reachable: true, open_decisions: length}' "$scratch/kiln")"
fi

# --- Report ------------------------------------------------------------------

report="$(
  jq -n -c \
    --argjson deck "$deck_json" \
    --argjson flow "$flow_json" \
    --argjson doctor "$doctor_json" \
    --argjson kiln "$kiln_json" \
    --argjson power "$power_json" \
    --arg workspace "$workspace" '
    ($doctor.checks | map(select(.status == "warn" or .status == "fail"))) as $doctor_alerts
    | ($deck.cards | map({id, kind, title, severity, project})) as $cards
    | $deck.critical as $critical_cards
    | ($doctor.status == "fail" or ($doctor_alerts | any(.status == "fail"))) as $doctor_failed
    | [
        (if ($cards | length) > 0 then "\($cards | length) Decision Card(s) pending" else empty end),
        (if ($kiln.open_decisions // 0) > 0 then "\($kiln.open_decisions) Kiln decision(s) waiting for you" else empty end),
        ($doctor_alerts[] | "\(.name): \(.detail)"),
        (if $doctor.status == "fail" and ($doctor_alerts | length) == 0 then "onix-doctor failed" else empty end)
      ] as $alerts
    # As on aspen3, the shield mutes everything except critical cards and
    # failures.
    | ($critical_cards > 0 or $doctor_failed) as $critical
    | {
        level: (
          if $critical then "critical"
          elif $flow.active then "shield"
          elif ($alerts | length) > 0 then "attention"
          else "ok" end),
        critical: $critical,
        attention: (($cards | length) + ($kiln.open_decisions // 0) + ($doctor_alerts | length) + (if $doctor.status == "fail" and ($doctor_alerts | length) == 0 then 1 else 0 end)),
        pending: (($cards | length) + ($kiln.open_decisions // 0)),
        alerts: $alerts,
        flow_shield: $flow,
        deck: {count: ($cards | length), critical: $critical_cards, snoozed: $deck.snoozed, invalid: $deck.invalid, cards: $cards},
        kiln: $kiln,
        doctor: {status: $doctor.status, warnings: $doctor_alerts},
        power: $power,
        workspace: (if $workspace == "" then null else $workspace end)
      }'
)"

if [ "$format" = json ]; then
  printf '%s\n' "$report"
  exit 0
fi

jq -r '
  (if .flow_shield.active and .critical then "Flow Shield on, but \(.attention) item(s) need attention — critical"
   elif .flow_shield.active then "Flow Shield on since \(.flow_shield.since) — badges muted"
   elif .level == "ok" then "Nothing needs attention"
   else "\(.attention) item(s) need attention" end),
  (.alerts[] | "  ! \(.)"),
  "  Kiln:    \(if .kiln.reachable then "\(.kiln.open_decisions) open decision(s)" else .kiln.reason end)",
  "  Deck:    \(.deck.count) card(s)\(if .deck.critical > 0 then ", \(.deck.critical) critical" else "" end)\(if .deck.snoozed > 0 then ", \(.deck.snoozed) snoozed" else "" end)",
  "  Doctor:  \(.doctor.status)",
  "  Power:   \(.power.source)\(if .power.percent then " \(.power.percent)%" else "" end), offload \(.power.offload)",
  (if .workspace then "  Space:   \(.workspace)" else empty end)
' <<<"$report"
