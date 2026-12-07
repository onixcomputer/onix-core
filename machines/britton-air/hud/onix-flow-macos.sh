# shellcheck shell=bash
# onix-flow-macos: britton-air's Flow Shield, sharing aspen3's state file.
#
# Usage:
#   onix-flow-macos on [--minutes N] [--reason manual|focus]
#   onix-flow-macos off
#   onix-flow-macos toggle
#   onix-flow-macos status [--json]
#
# State lives in $XDG_STATE_HOME/onix-flow/state.json:
#   {"schema_version":1,"active":true,"since":"RFC3339","until":null,"reason":"manual|focus"}
# While it is active (and `until` has not passed) the menu bar HUD shows a calm
# shield instead of attention badges. Turning it off prints a three-line
# Return Brief of the Decision Cards that arrived meanwhile and posts it as a
# macOS notification. Every change triggers `onix_flow_change` in sketchybar so
# the HUD redraws at once.
#
# r[impl onix.britton-air.flow-shield]

state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
flow_dir="$state_home/onix-flow"
flow_file="$flow_dir/state.json"
cards_dir="$state_home/onix-deck/cards"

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
  jq -c '
    def epoch: if type == "string"
      then (sub("\\.[0-9]+"; "") | sub("(\\+00:00|\\+0000)$"; "Z") | try fromdateiso8601 catch null)
      else null end;
    (.until | epoch) as $until
    | {
        schema_version: 1,
        active: ((.active == true) and ($until == null or $until > now)),
        since: (.since // null),
        until: (.until // null),
        reason: (.reason // "manual")
      }' <<<"$raw"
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

# Cards created at or after the epoch in $1, as {count, critical, titles}.
cards_since() {
  local since=$1 file
  {
    for file in "$cards_dir"/*.json; do
      [ -e "$file" ] || continue
      jq -c 'select(type == "object" and .schema_version == 1)
        | {title: (.title // .id // "untitled card"), severity: (.severity // "info"), created_at: (.created_at // null)}' \
        "$file" 2>/dev/null || true
    done
  } | jq -s -c --argjson since "$since" '
    def epoch: if type == "string"
      then (sub("\\.[0-9]+"; "") | sub("(\\+00:00|\\+0000)$"; "Z") | try fromdateiso8601 catch null)
      else null end;
    map(select((.created_at | epoch) as $t | $t != null and $t >= $since))
    | {count: length, critical: (map(select(.severity == "critical")) | length), titles: (map(.title) | .[0:2])}'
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
  [[ -z $minutes || $minutes =~ ^[1-9][0-9]*$ ]] || die "--minutes must be a positive whole number"

  write_state "$(jq -n -c --arg reason "$reason" --arg minutes "$minutes" '
    (now | floor) as $now
    | {
        schema_version: 1,
        active: true,
        since: ($now | todate),
        until: (if $minutes == "" then null else ($now + ($minutes | tonumber) * 60 | todate) end),
        reason: $reason
      }')"
  refresh_hud
  if [ -n "$minutes" ]; then
    echo "Flow Shield on for ${minutes} min"
  else
    echo "Flow Shield on"
  fi
}

flow_off() {
  local state since_epoch brief
  state=$(current_state)
  since_epoch=$(jq -r '.since | if type == "string"
    then (sub("\\.[0-9]+"; "") | sub("(\\+00:00|\\+0000)$"; "Z") | try fromdateiso8601 catch 0)
    else 0 end | floor' <<<"$state")
  write_state "$(jq -c '.active = false | .since = (now | floor | todate) | .until = null' <<<"$state")"
  refresh_hud

  brief=$(cards_since "$since_epoch" | jq -r --argjson since "$since_epoch" '
    (((now - $since) / 60) | floor) as $mins
    | [
        (if $since > 0 then "• Flow lasted \($mins / 60 | floor)h \($mins % 60)m" else "• Flow Shield was not on" end),
        (if .count == 0 then "• No Decision Cards arrived"
         else "• \(.count) Decision Card(s) arrived\(if .critical > 0 then ", \(.critical) critical" else "" end)" end),
        (if .count == 0 then "• Nothing is waiting for you"
         else "• Next: \(.titles | join("; "))" end)
      ]
    | join("\n")')
  printf 'Return Brief\n%s\n' "$brief"
  notify "Return Brief" "$brief"
}

flow_status() {
  local state count=0 file
  state=$(current_state)
  for file in "$cards_dir"/*.json; do
    [ -e "$file" ] || continue
    if jq -e 'type == "object" and .schema_version == 1' "$file" >/dev/null 2>&1; then
      count=$((count + 1))
    fi
  done
  if [ "${1:-}" = --json ]; then
    jq -c --argjson cards "$count" '. + {queued_cards: $cards}' <<<"$state"
  else
    jq -r --argjson cards "$count" '
      if .active then "Flow Shield on since \(.since)\(if .until then " until \(.until)" else "" end) (\(.reason)); \($cards) card(s) queued"
      else "Flow Shield off; \($cards) card(s) queued" end' <<<"$state"
  fi
}

case "${1:-}" in
on)
  shift
  flow_on "$@"
  ;;
off) flow_off ;;
toggle)
  if [ "$(current_state | jq -r .active)" = true ]; then
    flow_off
  else
    flow_on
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
