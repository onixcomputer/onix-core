# shellcheck shell=bash
# onix-flow-macos: britton-air's Flow Shield, sharing aspen3's state file.
#
# Usage:
#   onix-flow-macos on [--minutes N] [--reason manual|focus]
#   onix-flow-macos off
#   onix-flow-macos toggle
#   onix-flow-macos status [--json]
#
# State lives in $XDG_STATE_HOME/onix-flow/state.json, aspen3's contract:
#   {"schema_version":1,"active":true,"since":"RFC3339","until":null,"reason":"manual|focus"}
# While it is active (and `until` has not passed) the menu bar HUD shows a calm
# shield instead of attention badges; critical cards and failed doctor checks
# still show. `on` while the shield is up keeps its `since` and only changes
# `until` and `reason`. `off` records `active: false` with `until` set to the
# moment the shield ended (its `until` when that already passed) and keeps
# `since`, then prints a three-line Return Brief of the cards that arrived
# meanwhile and of older ones still waiting, and posts it as a macOS
# notification; when the shield was already off it says so and changes
# nothing. `status --json` prints {schema_version, active, since, until,
# reason, queued} like aspen3's onix-flow, `queued` being the pending cards.
# Cards are read through onix-deck-pending-macos, so snoozed, archived and
# malformed cards never count. Every change triggers `onix_flow_change` in
# sketchybar so the HUD redraws at once.
#
# r[impl onix.britton-air.flow-shield]

state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
flow_dir="$state_home/onix-flow"
flow_file="$flow_dir/state.json"

# RFC 3339 (fractional seconds and Z or ±HH:MM offset optional) to epoch seconds.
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

die() {
  printf 'onix-flow-macos: %s\n' "$*" >&2
  exit 2
}

usage() {
  cat <<'EOF'
usage: onix-flow-macos on [--minutes N] [--reason manual|focus]
       onix-flow-macos off
       onix-flow-macos toggle
       onix-flow-macos status [--json]
EOF
}

# The current state as one JSON object with `active` already reconciled
# against `until`; a missing or unreadable file reads as inactive.
current_state() {
  local raw='{}'
  if [ -s "$flow_file" ] && jq -e 'type == "object"' "$flow_file" >/dev/null 2>&1; then
    raw=$(cat "$flow_file")
  fi
  jq -c "$epoch_def"'
    (.until | epoch) as $until
    | {
        schema_version: 1,
        recorded: (.active == true),
        active: ((.active == true) and ($until == null or $until > now)),
        since: (.since // null),
        until: (.until // null),
        reason: (.reason // "manual")
      }' <<<"$raw"
}

# The pending cards as onix-deck counts them; empty when the helper fails.
pending_cards() {
  local deck=""
  if command -v onix-deck-pending-macos >/dev/null 2>&1; then
    deck=$(onix-deck-pending-macos 2>/dev/null || true)
  elif [ -n "${BASH_SOURCE[0]:-}" ] && [ -r "${BASH_SOURCE[0]%/*}/onix-deck-pending-macos.sh" ]; then
    deck=$(bash "${BASH_SOURCE[0]%/*}/onix-deck-pending-macos.sh" 2>/dev/null || true)
  fi
  if jq -e 'type == "object" and (.cards | type == "array")' >/dev/null 2>&1 <<<"$deck"; then
    printf '%s\n' "$deck"
  else
    echo '{"total":0,"critical":0,"snoozed":0,"invalid":0,"cards":[]}'
  fi
}

write_state() {
  mkdir -p "$flow_dir"
  local tmp
  tmp=$(mktemp "$flow_dir/.state.XXXXXX")
  printf '%s\n' "$1" >"$tmp"
  mv -f "$tmp" "$flow_file"
}

refresh_hud() {
  if command -v sketchybar >/dev/null 2>&1; then
    sketchybar --trigger onix_flow_change >/dev/null 2>&1 || true
  fi
}

notify() {
  [ -x /usr/bin/osascript ] || return 0
  /usr/bin/osascript - "$1" "$2" >/dev/null 2>&1 <<'EOF' || true
on run argv
  display notification (item 2 of argv) with title (item 1 of argv)
end run
EOF
}

# The pending cards split at the epoch in $1:
# {count, critical, titles, total, older} where count/critical/titles cover
# the cards created at or after it and older counts the rest.
cards_since() {
  pending_cards | jq -c --argjson since "$1" '
    .cards as $all
    | ($all | map(select(.created_epoch >= $since))) as $new
    | {
        count: ($new | length),
        critical: ($new | map(select(.severity == "critical")) | length),
        titles: ($new | map(.title) | .[0:2]),
        total: ($all | length),
        older: (($all | length) - ($new | length))
      }'
}

flow_on() {
  local minutes="" reason=manual
  while (($#)); do
    case "$1" in
    --minutes)
      [ $# -ge 2 ] || die "--minutes needs a number"
      minutes=$2
      shift
      ;;
    --minutes=*) minutes=${1#--minutes=} ;;
    --reason)
      [ $# -ge 2 ] || die "--reason needs manual or focus"
      reason=$2
      shift
      ;;
    --reason=*) reason=${1#--reason=} ;;
    *) die "unknown option $1" ;;
    esac
    shift
  done
  case "$reason" in manual | focus) ;; *) die "--reason must be manual or focus" ;; esac
  [[ -z $minutes || ($minutes =~ ^[1-9][0-9]{0,3}$ && $minutes -le 1440) ]] ||
    die "--minutes takes a whole number from 1 to 1440"

  # Re-enabling a shield that is still up keeps its start, as on aspen3.
  local state
  state=$(current_state)
  write_state "$(jq -c --arg reason "$reason" --arg minutes "$minutes" '
    (now | floor) as $now
    | {
        schema_version: 1,
        active: true,
        since: (if .active and (.since | type) == "string" then .since else ($now | todate) end),
        until: (if $minutes == "" then null else ($now + ($minutes | tonumber) * 60 | todate) end),
        reason: $reason
      }' <<<"$state")"
  refresh_hud
  current_state | jq -r '"Flow Shield on since \(.since)\(if .until then " until \(.until)" else "" end)"'
}

flow_off() {
  local state brief
  state=$(current_state)
  if [ "$(jq -r .recorded <<<"$state")" != true ]; then
    echo "Flow Shield is already off"
    return 0
  fi
  # An elapsed shield ended at its `until`, not when it was noticed.
  state=$(jq -c "$epoch_def"'
    (now | floor) as $now
    | ((.since | epoch) // $now) as $since
    | ([(.until | epoch) // $now, $now] | min) as $ended
    | . + {since: (.since // ($since | todate)), since_epoch: $since, ended_epoch: $ended, ended: ($ended | todate)}' <<<"$state")
  write_state "$(jq -c '{schema_version: 1, active: false, since, until: .ended, reason}' <<<"$state")"
  refresh_hud

  brief=$(cards_since "$(jq -r .since_epoch <<<"$state")" | jq -r --argjson state "$state" '
    ((($state.ended_epoch - $state.since_epoch) / 60) | floor | if . < 0 then 0 else . end) as $mins
    | [
        "• Flow lasted \($mins / 60 | floor)h \($mins % 60)m",
        (if .count == 0 then "• No new Decision Cards arrived"
         else "• \(.count) new Decision Card(s)\(if .critical > 0 then ", \(.critical) critical" else "" end), \(.total) pending in all" end),
        (if .count > 0 then "• Next: \(.titles | join("; "))"
         elif .older > 0 then "• \(.older) older card(s) still waiting"
         else "• Nothing is waiting for you" end)
      ]
    | join("\n")')
  printf 'Return Brief\n%s\n' "$brief"
  notify "Return Brief" "$brief"
}

flow_status() {
  local state queued
  state=$(current_state)
  queued=$(pending_cards | jq -r .total)
  if [ "${1:-}" = --json ]; then
    jq -c --argjson queued "$queued" '{schema_version: 1, active, since, until, reason, queued: $queued}' <<<"$state"
  else
    jq -r --argjson queued "$queued" '
      if .active then "Flow Shield on since \(.since)\(if .until then " until \(.until)" else "" end) (\(.reason)); \($queued) card(s) queued"
      else "Flow Shield off; \($queued) card(s) queued" end' <<<"$state"
  fi
}

case "${1:-}" in
on)
  shift
  flow_on "$@"
  ;;
off) flow_off ;;
toggle)
  shift
  if [ "$(current_state | jq -r .active)" = true ]; then
    flow_off
  else
    flow_on "$@"
  fi
  ;;
status)
  shift
  case "${1:-}" in "" | --json) ;; *) die "usage: onix-flow-macos status [--json]" ;; esac
  flow_status "${1:-}"
  ;;
-h | --help)
  usage
  ;;
*)
  usage >&2
  exit 2
  ;;
esac
