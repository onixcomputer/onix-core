# shellcheck shell=bash
# sketchybar configuration for britton-air's twin HUD.
#
# hud-macos.nix prepends the shebang and:
#   ONIX_HUD_ITEM        store path of the onix-hud-item plugin
#   ONIX_HUD_BAR_HEIGHT  bar height in points (AeroSpace keeps the same top gap)
#
# Left: the focused AeroSpace workspace. Right: the attention cockpit, power
# and offload, and the clock. The native menu bar auto-hides behind it.
#
# r[impl onix.britton-air.twin-hud]

plugin="${ONIX_HUD_ITEM:?ONIX_HUD_ITEM is not set}"
height="${ONIX_HUD_BAR_HEIGHT:-32}"

sketchybar --add event aerospace_workspace_change \
  --add event onix_flow_change

sketchybar --bar \
  position=top \
  height="$height" \
  color=0xd916161e \
  blur_radius=20 \
  shadow=off \
  sticky=on \
  topmost=off \
  padding_left=12 \
  padding_right=12

sketchybar --default \
  updates=when_shown \
  icon.font="Menlo:Bold:14.0" \
  label.font="Menlo:Regular:12.0" \
  icon.color=0xffc0caf5 \
  label.color=0xffc0caf5 \
  padding_left=6 \
  padding_right=6 \
  icon.padding_right=4

sketchybar --add item workspace left \
  --set workspace icon.drawing=off script="$plugin workspace" \
  --subscribe workspace aerospace_workspace_change front_app_switched system_woke mouse.clicked

sketchybar --add item clock right \
  --set clock icon.drawing=off update_freq=30 script="$plugin clock" \
  --subscribe clock system_woke

sketchybar --add item power right \
  --set power icon.drawing=off update_freq=60 script="$plugin power" \
  --subscribe power power_source_change system_woke

sketchybar --add item cockpit right \
  --set cockpit update_freq=30 script="$plugin cockpit" \
  --subscribe cockpit onix_flow_change system_woke mouse.clicked

sketchybar --update
