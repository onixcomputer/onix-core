#!/usr/bin/env bash
# Atomic single-node verification adapter for the aspen3 OP-XY desktop UI stack
# (Niri, Rio, Noctalia rex-fleet plugin, 4K Braun grille wallpaper, live Wayland
# compositor geometry, and non-intrusive grim screenshot capture).
#
# Designed to run both standalone and as Node 1 (`aspen3-desktop-ui`) in
# OnixResearch/rex-android/workflows/cross-ui-verify.ncl under Lattice.
# Uses only pure bash, jq, awk, grep, niri, noctalia, grim, file, systemctl
# (no python3 required).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
OUT_DIR="${ASPEN3_UI_QA_OUT:-${TMPDIR:-/tmp}/aspen3-ui-qa}"
mkdir -p "$OUT_DIR"

fail() {
  printf 'aspen3-ui-audit: FAIL: %s\n' "$*" >&2
  exit 1
}

command -v jq >/dev/null 2>&1 || fail "jq is required in PATH"
command -v grep >/dev/null 2>&1 || fail "grep is required in PATH"
command -v awk >/dev/null 2>&1 || fail "awk is required in PATH"

NIRI_NIX="$REPO_ROOT/inventory/home-profiles/brittonr/noctalia/niri.nix"
RIO_NIX="$REPO_ROOT/inventory/home-profiles/brittonr/noctalia/rio.nix"
REX_FLEET_DIR="$REPO_ROOT/inventory/home-profiles/brittonr/noctalia/plugins/rex-fleet"
WIDGET_LUAU="$REX_FLEET_DIR/widget.luau"
WALLPAPER_NIX="$REPO_ROOT/inventory/home-profiles/shared/desktop/opxy-braun-wallpaper.nix"

for req_file in "$NIRI_NIX" "$RIO_NIX" "$WIDGET_LUAU" "$WALLPAPER_NIX"; do
  [[ -f "$req_file" ]] || fail "required repository file missing: $req_file"
done

# ── Part A: Declarative Config & Theme Parity Checks (headless & live) ────

# A1. Noctalia plugin lint
noctalia_lint="skipped"
if command -v noctalia >/dev/null 2>&1; then
  lint_rc=0
  lint_out="$(noctalia plugins lint "$REX_FLEET_DIR" 2>&1)" || lint_rc=$?
  if (( lint_rc != 0 )); then
    fail "noctalia plugins lint exited $lint_rc: $lint_out"
  fi
  if ! grep -Fq "0 errors, 0 warnings" <<<"$lint_out"; then
    fail "noctalia plugins lint did not report '0 errors, 0 warnings': $lint_out"
  fi
  noctalia_lint="pass"
fi

# A2. OP-XY palette & host-accent parity
opxy_host_hexes=(
  "#FF4500"
  "#7890A8"
  "#2EBD6E"
  "#E5A93C"
  "#A8A8A4"
  "#8E8E93"
)
retired_hexes=(
  "#06b6d4"
  "#0b0b0d"
  "#18181c"
)

for host_file in "$NIRI_NIX" "$WIDGET_LUAU"; do
  for hex in "${opxy_host_hexes[@]}"; do
    grep -Fq "$hex" "$host_file" || fail "missing OP-1 encoder host hex $hex in $host_file"
  done
done

for theme_file in "$NIRI_NIX" "$RIO_NIX" "$WIDGET_LUAU"; do
  for retired in "${retired_hexes[@]}"; do
    if grep -Fqi "$retired" "$theme_file"; then
      fail "retired hex $retired still present in $theme_file"
    fi
  done
done
opxy_palette_parity="pass"

# A3. Rio OP-XY terminal config check (base tokens + Plain mode + 16 ANSI colors)
rio_required_lines=(
  'mode = "Plain"'
  'background = "#000000"'
  'foreground = "#F2F1ED"'
  'cursor = "#FF4500"'
  'selection-background = "#242424"'
  'black = "#141414"'
  'red = "#D9534F"'
  'green = "#4CAF78"'
  'yellow = "#E0A84B"'
  'blue = "#6F8FA8"'
  'magenta = "#B08498"'
  'cyan = "#6CA39E"'
  'white = "#D8D6D0"'
  'light-black = "#555553"'
  'light-red = "#FF4500"'
  'light-green = "#2EBD6E"'
  'light-yellow = "#E5A93C"'
  'light-blue = "#8BA9C2"'
  'light-magenta = "#C49BB0"'
  'light-cyan = "#88BCB6"'
  'light-white = "#F2F1ED"'
)

for line in "${rio_required_lines[@]}"; do
  grep -Fq "$line" "$RIO_NIX" || fail "rio.nix missing required OP-XY config entry: $line"
done
rio_config_parity="pass"

# A4. 4K Braun grille wallpaper check (declarative + on-disk PNG if deployed)
for token in '3840' '2160' '#000000' '#161616'; do
  grep -Fq "$token" "$WALLPAPER_NIX" || fail "opxy-braun-wallpaper.nix missing token: $token"
done
braun_wallpaper_nix="pass"

braun_wallpaper_disk="absent"
disk_wallpaper="${XDG_DATA_HOME:-$HOME/.local/share}/wallpapers/opxy-braun-grille.png"
if [[ -e "$disk_wallpaper" ]]; then
  command -v file >/dev/null 2>&1 || fail "file utility is required to inspect $disk_wallpaper"
  wp_file_info="$(file -b -L "$disk_wallpaper")"
  if [[ "$wp_file_info" != *"PNG image data"* ]] || [[ "$wp_file_info" != *"3840 x 2160"* ]]; then
    fail "$disk_wallpaper is not a valid 3840 x 2160 PNG: $wp_file_info"
  fi
  braun_wallpaper_disk="pass"
fi

# A5. Live ~/.config/niri/config.kdl validation
niri_config_validate="skipped"
live_niri_config="${XDG_CONFIG_HOME:-$HOME/.config}/niri/config.kdl"
if command -v niri >/dev/null 2>&1 && [[ -f "$live_niri_config" ]]; then
  niri_val_rc=0
  niri_val_out="$(niri validate -c "$live_niri_config" 2>&1)" || niri_val_rc=$?
  if (( niri_val_rc != 0 )); then
    fail "niri validate -c $live_niri_config failed (exit $niri_val_rc): $niri_val_out"
  fi
  niri_config_validate="pass"
fi

# ── Part B: Live aspen3 Niri + Wayland Compositor Geometric Audit ─────────

probe_user_service() {
  local svc="$1"
  local state=""
  if ! command -v systemctl >/dev/null 2>&1; then
    printf 'unavailable'
    return 0
  fi
  state="$(systemctl --user is-active "$svc" 2>/dev/null || true)"
  state="${state%%$'\n'*}"
  if [[ -z "$state" ]]; then
    printf 'unavailable'
  else
    printf '%s' "$state"
  fi
}

rex_service_state="$(probe_user_service rex.service)"
noctalia_service_state="$(probe_user_service noctalia.service)"
rex_niri_daemon_state="$(probe_user_service rex-niri-daemon.service)"

uid_num="$(id -u)"
runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$uid_num}"

detected_niri_sock=""
if [[ -n "${NIRI_SOCKET:-}" && -S "${NIRI_SOCKET}" ]]; then
  detected_niri_sock="$NIRI_SOCKET"
else
  shopt -s nullglob
  niri_socks=("$runtime_dir"/niri.*.sock)
  shopt -u nullglob
  for cand in "${niri_socks[@]}"; do
    if [[ -S "$cand" ]]; then
      detected_niri_sock="$cand"
      break
    fi
  done
fi

live_niri="false"
output_count=0
primary_output=""
total_workspaces=0
active_workspaces=0
window_count=0
rex_windows=0
terminal_windows=0
degenerate_windows=0
layout_anomalies=0
screenshot_status="skipped"
screenshot_path=""
screenshot_width=0
screenshot_height=0

if command -v niri >/dev/null 2>&1 && [[ -n "$detected_niri_sock" ]]; then
  export NIRI_SOCKET="$detected_niri_sock"
  live_niri="true"

  outputs_json="$(niri msg -j outputs)" || fail "niri msg -j outputs failed on $NIRI_SOCKET"
  workspaces_json="$(niri msg -j workspaces)" || fail "niri msg -j workspaces failed on $NIRI_SOCKET"
  windows_json="$(niri msg -j windows)" || fail "niri msg -j windows failed on $NIRI_SOCKET"

  output_count="$(jq '[.[] | select(.logical != null)] | length' <<<"$outputs_json")"
  if (( output_count < 1 )); then
    fail "expected at least 1 enabled Niri output, found $output_count"
  fi

  invalid_outputs="$(jq '[.[] | select(.logical != null) | select((.logical.width // 0) <= 0 or (.logical.height // 0) <= 0 or (.logical.scale // 0) <= 0)] | length' <<<"$outputs_json")"
  if (( invalid_outputs > 0 )); then
    fail "found $invalid_outputs enabled Niri output(s) with non-positive logical dimensions or scale"
  fi

  total_workspaces="$(jq 'length' <<<"$workspaces_json")"
  active_workspaces="$(jq '[.[] | select(.is_active == true)] | length' <<<"$workspaces_json")"
  window_count="$(jq 'length' <<<"$windows_json")"
  rex_windows="$(jq '[.[] | select((.app_id // "") | test("^rex\\."))] | length' <<<"$windows_json")"
  terminal_windows="$(jq '[.[] | select((.app_id // "") | test("^(rex\\.|rio$|Rio$|org\\.wezfurlong\\.wezterm$|com\\.mitchellh\\.ghostty$|kitty$|foot$|Alacritty$)"))] | length' <<<"$windows_json")"

  degenerate_windows="$(jq '
    [.[] | select(
      (.layout.window_size[0] // 0) <= 0 or
      (.layout.window_size[1] // 0) <= 0 or
      (.layout.tile_size[0] // 0) <= 0 or
      (.layout.tile_size[1] // 0) <= 0
    )] | length
  ' <<<"$windows_json")"
  if (( degenerate_windows > 0 )); then
    degenerate_detail="$(jq -c '[.[] | select((.layout.window_size[0] // 0) <= 0 or (.layout.window_size[1] // 0) <= 0 or (.layout.tile_size[0] // 0) <= 0 or (.layout.tile_size[1] // 0) <= 0) | {id, app_id, layout}]' <<<"$windows_json")"
    fail "found $degenerate_windows degenerate Niri window(s): $degenerate_detail"
  fi

  anomalies_json="$(jq -cn \
    --argjson outputs "$outputs_json" \
    --argjson workspaces "$workspaces_json" \
    --argjson windows "$windows_json" '
    ($workspaces | map({key: (.id | tostring), value: .}) | from_entries) as $ws_by_id |
    [
      $windows[] |
      . as $w |
      ($ws_by_id[($w.workspace_id | tostring)] // null) as $ws |
      (if $ws != null then ($outputs[$ws.output] // null) else null end) as $out |
      ($w.layout.window_size[0] // 0) as $ww |
      ($w.layout.window_size[1] // 0) as $wh |
      ($w.layout.tile_size[0] // 0) as $tw |
      ($w.layout.tile_size[1] // 0) as $th |
      ($out.logical.width // 0) as $ow |
      ($out.logical.height // 0) as $oh |
      $w.layout.tile_pos_in_workspace_view as $pos |
      select(
        ($ws == null) or
        ($out == null) or
        ($out.logical == null) or
        ($ww > ($tw + 2)) or
        ($wh > ($th + 2)) or
        ((($w.is_floating // false) | not) and ($ow > 0) and ($oh > 0) and (($tw > ($ow + 4)) or ($th > ($oh + 4)))) or
        (($w.is_floating // false) and ($pos != null) and ($ow > 0) and ($oh > 0) and (
          (($pos[0] + $tw) <= 0) or ($pos[0] >= $ow) or
          (($pos[1] + $th) <= 0) or ($pos[1] >= $oh)
        ))
      ) |
      {id: $w.id, app_id: $w.app_id, is_floating: $w.is_floating, workspace_id: $w.workspace_id, layout: $w.layout}
    ]
  ')"
  layout_anomalies="$(jq 'length' <<<"$anomalies_json")"
  if (( layout_anomalies > 0 )); then
    fail "found $layout_anomalies Niri layout anomalie(s): $anomalies_json"
  fi

  # Select primary output: focused workspace output (if enabled), else origin (0,0), else first enabled output.
  primary_output="$(jq -rn \
    --argjson outputs "$outputs_json" \
    --argjson workspaces "$workspaces_json" '
    ([ $workspaces[] | select(.is_focused == true) | .output ] | first // null) as $focused |
    if ($focused != null and ($outputs[$focused].logical // null) != null) then
      $focused
    else
      ([ $outputs | to_entries[] | select(.value.logical != null and .value.logical.x == 0 and .value.logical.y == 0) | .key ] | first)
      // ([ $outputs | to_entries[] | select(.value.logical != null) | .key ] | sort | first // "")
    end
  ')"

  # Detect live Wayland display socket for non-intrusive grim screenshot capture.
  detected_wayland=""
  if [[ -n "${WAYLAND_DISPLAY:-}" && -S "$runtime_dir/${WAYLAND_DISPLAY}" ]]; then
    detected_wayland="$WAYLAND_DISPLAY"
  else
    shopt -s nullglob
    wl_cands=("$runtime_dir"/wayland-*)
    shopt -u nullglob
    for cand in "${wl_cands[@]}"; do
      if [[ -S "$cand" ]]; then
        detected_wayland="$(basename "$cand")"
        break
      fi
    done
  fi

  if command -v grim >/dev/null 2>&1 && [[ -n "$detected_wayland" && -n "$primary_output" ]]; then
    command -v file >/dev/null 2>&1 || fail "file utility is required to validate grim screenshot"
    screenshot_path="$OUT_DIR/aspen3-screen.png"
    rm -f "$screenshot_path"
    if ! WAYLAND_DISPLAY="$detected_wayland" grim -o "$primary_output" "$screenshot_path" >/dev/null 2>&1; then
      fail "grim capture failed on WAYLAND_DISPLAY=$detected_wayland output=$primary_output"
    fi
    [[ -s "$screenshot_path" ]] || fail "grim produced empty screenshot at $screenshot_path"

    shot_file_info="$(file -b "$screenshot_path")"
    if [[ "$shot_file_info" != *"PNG image data"* ]]; then
      fail "grim output is not valid PNG image data: $shot_file_info"
    fi

    dims_pair="$(awk 'match($0, /[0-9]+[[:space:]]*x[[:space:]]*[0-9]+/) {
      s = substr($0, RSTART, RLENGTH);
      gsub(/[[:space:]]/, "", s);
      sub(/x/, " ", s);
      print s;
      exit
    }' <<<"$shot_file_info")"
    [[ -n "$dims_pair" ]] || fail "could not parse PNG dimensions from file output: $shot_file_info"
    read -r screenshot_width screenshot_height <<<"$dims_pair"

    if (( screenshot_width <= 0 || screenshot_height <= 0 )); then
      fail "invalid screenshot dimensions ${screenshot_width}x${screenshot_height}"
    fi

    expected_dims="$(jq -r --arg out "$primary_output" '
      .[$out] as $o |
      $o.modes[$o.current_mode] as $m |
      ($o.logical.transform // "Normal") as $t |
      if ($t == "90" or $t == "270" or $t == "Flipped90" or $t == "Flipped270") then
        "\($m.height) \($m.width)"
      else
        "\($m.width) \($m.height)"
      end
    ' <<<"$outputs_json")"
    read -r expected_width expected_height <<<"$expected_dims"

    if (( screenshot_width != expected_width || screenshot_height != expected_height )); then
      fail "screenshot dimensions ${screenshot_width}x${screenshot_height} do not match $primary_output physical size ${expected_width}x${expected_height}"
    fi
    screenshot_status="pass"
  fi
fi

# Emit ONE compact JSON object to stdout
jq -cn \
  --arg stage "aspen3-desktop-ui" \
  --arg status "pass" \
  --argjson live_niri "$live_niri" \
  --argjson outputs "$output_count" \
  --arg primary_output "$primary_output" \
  --argjson total_workspaces "$total_workspaces" \
  --argjson active_workspaces "$active_workspaces" \
  --argjson windows "$window_count" \
  --argjson rex_windows "$rex_windows" \
  --argjson terminal_windows "$terminal_windows" \
  --argjson degenerate_windows "$degenerate_windows" \
  --argjson layout_anomalies "$layout_anomalies" \
  --arg noctalia_lint "$noctalia_lint" \
  --arg opxy_palette_parity "$opxy_palette_parity" \
  --arg rio_config_parity "$rio_config_parity" \
  --arg braun_wallpaper_nix "$braun_wallpaper_nix" \
  --arg braun_wallpaper_disk "$braun_wallpaper_disk" \
  --arg niri_config_validate "$niri_config_validate" \
  --arg rex_svc "$rex_service_state" \
  --arg noctalia_svc "$noctalia_service_state" \
  --arg rex_niri_daemon_svc "$rex_niri_daemon_state" \
  --arg screenshot_status "$screenshot_status" \
  --arg screenshot_path "$screenshot_path" \
  --argjson screenshot_width "$screenshot_width" \
  --argjson screenshot_height "$screenshot_height" \
  '{
    stage: $stage,
    status: $status,
    live_niri: $live_niri,
    outputs: $outputs,
    primary_output: (if $primary_output == "" then null else $primary_output end),
    total_workspaces: $total_workspaces,
    active_workspaces: $active_workspaces,
    windows: $windows,
    rex_windows: $rex_windows,
    terminal_windows: $terminal_windows,
    degenerate_windows: $degenerate_windows,
    layout_anomalies: $layout_anomalies,
    noctalia_lint: $noctalia_lint,
    opxy_palette_parity: $opxy_palette_parity,
    rio_config_parity: $rio_config_parity,
    braun_wallpaper_nix: $braun_wallpaper_nix,
    braun_wallpaper_disk: $braun_wallpaper_disk,
    niri_config_validate: $niri_config_validate,
    services: {
      rex: $rex_svc,
      noctalia: $noctalia_svc,
      rex_niri_daemon: $rex_niri_daemon_svc
    },
    screenshot: {
      status: $screenshot_status,
      path: (if $screenshot_path == "" then null else $screenshot_path end),
      width: $screenshot_width,
      height: $screenshot_height
    }
  }'
