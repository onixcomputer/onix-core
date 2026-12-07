# shellcheck shell=bash
# onix-hud-item: the sketchybar plugin behind every britton-air HUD item.
#
# Usage: onix-hud-item cockpit|workspace|power|clock
#
# sketchybar runs it with NAME (the item), SENDER (the event) and, for
# mouse.clicked, BUTTON. Colours follow a calm palette: nothing turns red
# unless something is critical, and while Flow Shield is on only a critical
# card or a failed doctor check breaks through (as on aspen3).
#
#   cockpit    ◇ nothing pending · ◆ N attention (amber) or critical (red,
#              shown even under Flow Shield) · ⛨ Flow Shield with nothing
#              critical. Left click opens onix-deck-macos when cards or
#              Kiln decisions are pending, otherwise onix-jump-macos; right
#              click toggles Flow Shield.
#   workspace  the focused AeroSpace workspace (FOCUSED_WORKSPACE from
#              AeroSpace's exec-on-workspace-change, else asked directly).
#              Click opens onix-jump-macos.
#   power      battery level plus where onix-offload sends work:
#              ⚡remote on battery, local on AC.
#   clock      weekday, date and time.
#
# r[impl onix.britton-air.twin-hud]

muted=0xff7f849c
calm=0xff7aa2f7
amber=0xffe0af68
red=0xfff7768e
text=0xffc0caf5

item="${NAME:-${1:-}}"
sender="${SENDER:-}"

set_item() {
  sketchybar --set "$item" "$@"
}

# Launch a GUI helper without holding the plugin (sketchybar waits for it).
detach() {
  nohup "$@" </dev/null >/dev/null 2>&1 &
}

cockpit() {
  if [ "$sender" = mouse.clicked ]; then
    if [ "${BUTTON:-left}" = right ]; then
      detach onix-flow-macos toggle
    elif [ "$(fleet-cockpit-macos --json | jq -r '.pending')" -gt 0 ]; then
      detach onix-deck-macos
    else
      detach onix-jump-macos
    fi
    return
  fi

  local report level attention icon color label
  report=$(fleet-cockpit-macos --json 2>/dev/null || echo '{"level":"ok","attention":0}')
  # Critical cards and failed doctor checks outrank the shield.
  level=$(jq -r 'if .critical == true or (.deck.critical // 0) > 0 then "critical" else .level // "ok" end' <<<"$report")
  attention=$(jq -r '.attention // 0' <<<"$report")
  label=""
  case "$level" in
  shield)
    icon="⛨"
    color=$calm
    ;;
  critical)
    icon="◆"
    color=$red
    if [ "$attention" -gt 0 ] 2>/dev/null; then
      label=$attention
    else
      label="!"
    fi
    ;;
  attention)
    icon="◆"
    color=$amber
    label=$attention
    ;;
  *)
    icon="◇"
    color=$muted
    ;;
  esac
  if [ -n "$label" ]; then
    set_item icon="$icon" icon.color="$color" label="$label" label.color="$color" label.drawing=on
  else
    set_item icon="$icon" icon.color="$color" label.drawing=off
  fi
}

workspace() {
  if [ "$sender" = mouse.clicked ]; then
    detach onix-jump-macos
    return
  fi
  local focused="${FOCUSED_WORKSPACE:-}"
  if [ -z "$focused" ]; then
    focused=$(timeout 0.5 aerospace list-workspaces --focused 2>/dev/null | head -n 1 || true)
  fi
  set_item label="${focused:-·}" label.color="$text"
}

power() {
  local status source percent offload label color
  status=$(onix-offload --status --json 2>/dev/null || echo '{}')
  source=$(jq -r '.source // "unknown"' <<<"$status")
  percent=$(jq -r '.percent // empty' <<<"$status")
  offload=$(jq -r '.offload // "local"' <<<"$status")
  color=$muted
  if [ "$offload" = remote ]; then
    label="⚡remote"
    color=$calm
  else
    label="local"
  fi
  if [ -n "$percent" ]; then
    label="${percent}% ${label}"
    if [ "$source" = battery ] && [ "$percent" -le 15 ]; then
      color=$amber
    fi
  fi
  set_item label="$label" label.color="$color"
}

clock() {
  set_item label="$(date '+%a %d %b %H:%M')" label.color="$text"
}

case "${1:-$item}" in
cockpit) cockpit ;;
workspace) workspace ;;
power) power ;;
clock) clock ;;
*)
  echo "usage: onix-hud-item cockpit|workspace|power|clock" >&2
  exit 2
  ;;
esac
