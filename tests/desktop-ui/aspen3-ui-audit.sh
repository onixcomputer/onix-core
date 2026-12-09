#!/usr/bin/env bash
# Atomic single-node verification adapter for the aspen3 OP-XY desktop UI stack
# (Niri, Rio, Noctalia bar + rex-fleet plugin, 4K Braun grille wallpaper, live
# multi-monitor Wayland compositor geometry, pure-JDK pixel visual audit on
# every enabled output, live noctalia health, and live-vs-repo drift check).
#
# Designed to run both standalone and as Node 1 (`aspen3-desktop-ui`) in
# OnixResearch/rex-android/workflows/cross-ui-verify.ncl under Lattice.
# Uses pure bash, jq, awk, grep, niri, noctalia, grim, file, pgrep, journalctl,
# and JDK (javac/java) — zero python3 required.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
OUT_DIR="${ASPEN3_UI_QA_OUT:-${TMPDIR:-/tmp}/aspen3-ui-qa}"
STRICT_LIVE="${ASPEN3_STRICT_LIVE:-0}"
mkdir -p "$OUT_DIR"

WORK_TMP="$(mktemp -d)"
cleanup() {
  rm -rf "$WORK_TMP"
}
trap cleanup EXIT

fail() {
  printf 'aspen3-ui-audit: FAIL: %s\n' "$*" >&2
  exit 1
}

warn() {
  printf 'aspen3-ui-audit: WARN: %s\n' "$*" >&2
}

command -v jq >/dev/null 2>&1 || fail "jq is required in PATH"
command -v grep >/dev/null 2>&1 || fail "grep is required in PATH"
command -v awk >/dev/null 2>&1 || fail "awk is required in PATH"

NIRI_NIX="$REPO_ROOT/inventory/home-profiles/brittonr/noctalia/niri.nix"
RIO_NIX="$REPO_ROOT/inventory/home-profiles/brittonr/noctalia/rio.nix"
BAR_NIX="$REPO_ROOT/inventory/home-profiles/brittonr/noctalia/noctalia-sections/bar.nix"
REX_FLEET_DIR="$REPO_ROOT/inventory/home-profiles/brittonr/noctalia/plugins/rex-fleet"
WIDGET_LUAU="$REX_FLEET_DIR/widget.luau"
WALLPAPER_NIX="$REPO_ROOT/inventory/home-profiles/shared/desktop/opxy-braun-wallpaper.nix"
VISUAL_AUDIT_JAVA="$SCRIPT_DIR/DesktopVisualAudit.java"

for req_file in "$NIRI_NIX" "$RIO_NIX" "$BAR_NIX" "$WIDGET_LUAU" "$WALLPAPER_NIX" "$VISUAL_AUDIT_JAVA"; do
  [[ -f "$req_file" ]] || fail "required repository file missing: $req_file"
done

# ── Part A: Declarative Config, Bar Budget & Theme Parity (headless & live) ──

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

# A3. Bar budget & flush-bar visual hygiene checks on repo sources
grep -Fq 'radius = if config.bar.floating then 12 else 0;' "$BAR_NIX" \
  || fail "bar.nix must set radius = 0 when not floating to avoid flush top-bar corner ears"
grep -Fq 'max_length = 140;' "$BAR_NIX" \
  || fail "bar.nix must cap widget.media.max_length to 140"
grep -Fq 'active_window.max_length = 48;' "$BAR_NIX" \
  || fail "bar.nix must cap widget.active_window.max_length to 48"
grep -Fq 'local maxBarPills = 2' "$WIDGET_LUAU" \
  || fail "rex-fleet/widget.luau must cap maxBarPills = 2"
if grep -Fq 'portSuffix' "$WIDGET_LUAU"; then
  fail "rex-fleet/widget.luau must not append :port suffixes to bar pills"
fi
for removed_btn in 'act-desk-save' 'act-desk-restore' 'act-port-mesh' 'act-pour-desktop'; do
  if grep -Fq "$removed_btn" "$WIDGET_LUAU"; then
    fail "rex-fleet/widget.luau still renders removed top-bar button $removed_btn"
  fi
done
bar_budget_parity="pass"

# A4. Rio OP-XY terminal config check (base tokens + Plain mode + 16 ANSI colors)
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

# A5. 4K Braun grille wallpaper check (declarative + on-disk PNG if deployed)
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

# A6. Live ~/.config/niri/config.kdl validation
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

# ── Part B: Live Noctalia Process, Config Validation & Journal Health ────────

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
rex_niri_daemon_state="$(probe_user_service rex-niri-daemon.service)"

noctalia_process_state="not_running"
noctalia_pid=""
if command -v pgrep >/dev/null 2>&1; then
  noctalia_pid="$(pgrep -x noctalia 2>/dev/null | head -n 1 || true)"
  if [[ -z "$noctalia_pid" ]]; then
    # Nix-wrapped noctalia sets /proc/<pid>/comm to .noctalia-wrapp while argv[0] ends in /noctalia.
    noctalia_pid="$(pgrep -f '(^|/)(\.)?noctalia(-wrapped)?([[:space:]]|$)' 2>/dev/null | head -n 1 || true)"
  fi
  if [[ -n "$noctalia_pid" ]]; then
    noctalia_process_state="running"
  fi
fi

live_noctalia_config="${XDG_CONFIG_HOME:-$HOME/.config}/noctalia/config.toml"
noctalia_config_validate="skipped"
if command -v noctalia >/dev/null 2>&1 && [[ -f "$live_noctalia_config" ]]; then
  noc_val_rc=0
  noc_val_out="$(noctalia config validate "$live_noctalia_config" 2>&1)" || noc_val_rc=$?
  if (( noc_val_rc != 0 )); then
    noctalia_config_validate="fail"
    warn "noctalia config validate failed (exit $noc_val_rc): $noc_val_out"
  else
    noctalia_config_validate="pass"
  fi
fi

# Scan recent user journal (last 30m) for fatal noctalia/niri errors (excluding benign rex-niri tunnel logs).
journal_fatal_samples_json="[]"
journal_fatal_errors=0
if command -v journalctl >/dev/null 2>&1; then
  fatal_lines="$(
    journalctl --user --since '30 min ago' --no-pager 2>/dev/null \
      | grep -Ei '\b(noctalia|niri)\b' \
      | grep -Ev 'rex-niri|app-niri-' \
      | grep -Ei 'panic|fatal|segfault|SIGSEGV|SIGABRT|coredump|crashed|ERROR' \
      | tail -n 10 \
      || true
  )"
  if [[ -n "$fatal_lines" ]]; then
    journal_fatal_samples_json="$(jq -R . <<<"$fatal_lines" | jq -sc .)"
    journal_fatal_errors="$(jq 'length' <<<"$journal_fatal_samples_json")"
    warn "found $journal_fatal_errors fatal noctalia/niri journal entries in last 30m"
  fi
fi

# ── Part C: Live-vs-Repo Deployment Drift Check ──────────────────────────────

deployed_drift=()

# C1. Live Niri config drift
if [[ -f "$live_niri_config" ]]; then
  if grep -Fqi "#06b6d4" "$live_niri_config"; then
    deployed_drift+=("niri/config.kdl: still contains retired neon cyan #06b6d4 (rebuild/deploy pending)")
  fi
  if ! grep -Fq "#FF4500" "$live_niri_config"; then
    deployed_drift+=("niri/config.kdl: missing OP-XY host accent #FF4500")
  fi
fi

# C2. Live Noctalia config.toml drift + bar parameter extraction
live_bar_thickness=34
live_expect_flush="true"
live_rex_fleet_luau=""

if [[ -f "$live_noctalia_config" ]]; then
  live_bar_margin_edge="$(awk '
    /^\[bar\.main\]/ { in_sec=1; next }
    /^\[/ { in_sec=0 }
    in_sec && /^margin_edge[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/[[:space:]]/, ""); print; exit }
  ' "$live_noctalia_config")"
  live_bar_radius="$(awk '
    /^\[bar\.main\]/ { in_sec=1; next }
    /^\[/ { in_sec=0 }
    in_sec && /^radius[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/[[:space:]]/, ""); print; exit }
  ' "$live_noctalia_config")"
  live_bar_thickness_raw="$(awk '
    /^\[bar\.main\]/ { in_sec=1; next }
    /^\[/ { in_sec=0 }
    in_sec && /^thickness[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/[[:space:]]/, ""); print; exit }
  ' "$live_noctalia_config")"
  live_bar_end_line="$(awk '
    /^\[bar\.main\]/ { in_sec=1; next }
    /^\[/ { in_sec=0 }
    in_sec && /^end[[:space:]]*=/ { print; exit }
  ' "$live_noctalia_config")"
  live_media_max="$(awk '
    /^\[widget\.media\]/ { in_sec=1; next }
    /^\[/ { in_sec=0 }
    in_sec && /^max_length[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/[[:space:]]/, ""); print; exit }
  ' "$live_noctalia_config")"
  live_active_win_max="$(awk '
    /^\[widget\.active_window\]/ { in_sec=1; next }
    /^\[/ { in_sec=0 }
    in_sec && /^max_length[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*/, ""); gsub(/[[:space:]]/, ""); print; exit }
  ' "$live_noctalia_config")"

  if [[ "$live_bar_thickness_raw" =~ ^[0-9]+$ ]] && (( live_bar_thickness_raw > 0 )); then
    live_bar_thickness="$live_bar_thickness_raw"
  fi
  if [[ "$live_bar_margin_edge" =~ ^[0-9]+$ ]] && (( live_bar_margin_edge > 0 )); then
    live_expect_flush="false"
  fi

  if [[ "$live_bar_margin_edge" == "0" && -n "$live_bar_radius" && "$live_bar_radius" != "0" ]]; then
    deployed_drift+=("noctalia/config.toml: flush bar (margin_edge=0) has radius=$live_bar_radius (causes corner ears; repo sets 0)")
  fi

  if [[ -n "$live_bar_end_line" ]]; then
    end_widget_count="$(awk '{
      s = $0;
      sub(/^[^[]*\[/, "", s);
      sub(/\].*$/, "", s);
      n = split(s, a, ",");
      c = 0;
      for (i = 1; i <= n; i++) {
        gsub(/[[:space:]"]/, "", a[i]);
        if (length(a[i]) > 0) c++;
      }
      print c;
    }' <<<"$live_bar_end_line")"
    if [[ "$end_widget_count" =~ ^[0-9]+$ ]] && (( end_widget_count > 12 )); then
      deployed_drift+=("noctalia/config.toml: bar.main.end has $end_widget_count widgets (>12 budget; crowds eDP-1)")
    fi
    if grep -Eq '"(cpu|ram|disk)"' <<<"$live_bar_end_line"; then
      deployed_drift+=("noctalia/config.toml: bar.main.end still includes cpu/ram/disk sysmon widgets")
    fi
  fi

  if [[ "$live_media_max" =~ ^[0-9]+$ ]] && (( live_media_max > 180 )); then
    deployed_drift+=("noctalia/config.toml: widget.media.max_length=$live_media_max (>180; repo sets 140)")
  fi
  if [[ "$live_active_win_max" =~ ^[0-9]+$ ]] && (( live_active_win_max > 64 )); then
    deployed_drift+=("noctalia/config.toml: widget.active_window.max_length=$live_active_win_max (>64; repo sets 48)")
  fi

  # Resolve live rex-fleet plugin path (local override first, else brittonr plugins.source location).
  local_plugin_luau="${XDG_CONFIG_HOME:-$HOME/.config}/noctalia/plugins/rex-fleet/widget.luau"
  if [[ -f "$local_plugin_luau" ]]; then
    live_rex_fleet_luau="$local_plugin_luau"
  else
    brittonr_plugin_loc="$(awk '
      $0 == "[[plugins.source]]" {
        if (in_blk && is_brittonr && loc != "") { print loc; printed=1; exit }
        in_blk=1; loc=""; is_brittonr=0; next
      }
      /^\[/ {
        if (in_blk && is_brittonr && loc != "") { print loc; printed=1; exit }
        in_blk=0
      }
      in_blk && /^location[[:space:]]*=/ {
        v = $0; sub(/^[^"]*"/, "", v); sub(/".*$/, "", v); loc = v
      }
      in_blk && /^name[[:space:]]*=[[:space:]]*"brittonr"/ { is_brittonr=1 }
      END { if (!printed && in_blk && is_brittonr && loc != "") print loc }
    ' "$live_noctalia_config")"
    if [[ -n "$brittonr_plugin_loc" && -f "$brittonr_plugin_loc/rex-fleet/widget.luau" ]]; then
      live_rex_fleet_luau="$brittonr_plugin_loc/rex-fleet/widget.luau"
    fi
  fi
fi

# C3. Live rex-fleet/widget.luau drift
if [[ -n "$live_rex_fleet_luau" && -f "$live_rex_fleet_luau" ]]; then
  if ! grep -Fq 'local maxBarPills = 2' "$live_rex_fleet_luau"; then
    deployed_drift+=("rex-fleet/widget.luau: live deployed plugin does not cap maxBarPills = 2 ($live_rex_fleet_luau)")
  fi
  if grep -Fq 'portSuffix' "$live_rex_fleet_luau"; then
    deployed_drift+=("rex-fleet/widget.luau: live deployed plugin still appends :port suffix to bar pills")
  fi
  if grep -Fq 'act-pour-desktop' "$live_rex_fleet_luau" || grep -Fq 'act-desk-save' "$live_rex_fleet_luau"; then
    deployed_drift+=("rex-fleet/widget.luau: live deployed plugin still renders 4 top-bar action icon buttons")
  fi
  if grep -Fqi '#06b6d4' "$live_rex_fleet_luau"; then
    deployed_drift+=("rex-fleet/widget.luau: live deployed plugin still references retired #06b6d4")
  fi
fi

# C4. Live Rio config drift
live_rio_config="${XDG_CONFIG_HOME:-$HOME/.config}/rio/config.toml"
if [[ -f "$live_rio_config" ]]; then
  for req_rio in 'mode = "Plain"' 'background = "#000000"' 'foreground = "#F2F1ED"' 'cursor = "#FF4500"' 'selection-background = "#242424"'; do
    if ! grep -Fq "$req_rio" "$live_rio_config"; then
      deployed_drift+=("rio/config.toml: missing OP-XY setting '$req_rio'")
    fi
  done
fi

deployed_drift_json="[]"
deployed_drift_count="${#deployed_drift[@]}"
if (( deployed_drift_count > 0 )); then
  deployed_drift_json="$(printf '%s\n' "${deployed_drift[@]}" | jq -R . | jq -sc .)"
  for d in "${deployed_drift[@]}"; do
    warn "live drift: $d"
  done
fi

# ── Part D: Locate JDK & Compile Pure-Java Pixel Visual Auditor ──────────────

find_jdk_bin() {
  if [[ -n "${JAVA_HOME:-}" && -x "$JAVA_HOME/bin/javac" && -x "$JAVA_HOME/bin/java" ]]; then
    printf '%s' "$JAVA_HOME/bin"
    return 0
  fi
  if command -v javac >/dev/null 2>&1 && command -v java >/dev/null 2>&1; then
    dirname "$(command -v javac)"
    return 0
  fi
  local cand
  shopt -s nullglob
  for cand in /nix/store/*-openjdk-*/bin; do
    if [[ -x "$cand/javac" && -x "$cand/java" ]]; then
      shopt -u nullglob
      printf '%s' "$cand"
      return 0
    fi
  done
  shopt -u nullglob
  return 1
}

jdk_bin=""
audit_class_dir="$WORK_TMP/classes"
visual_auditor_ready="false"
if jdk_bin="$(find_jdk_bin)"; then
  mkdir -p "$audit_class_dir"
  if ! "$jdk_bin/javac" -d "$audit_class_dir" "$VISUAL_AUDIT_JAVA" 2>"$WORK_TMP/javac.err"; then
    fail "DesktopVisualAudit.java failed to compile: $(cat "$WORK_TMP/javac.err")"
  fi
  visual_auditor_ready="true"
else
  warn "no JDK (javac/java) found in JAVA_HOME, PATH, or /nix/store/*-openjdk-*/bin; pixel audit skipped"
fi

# ── Part E: Live Multi-Monitor Niri + Wayland Geometric & Pixel Audit ────────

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
output_audits_json="[]"
visual_violations_json="[]"
visual_violation_count=0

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

  # Check ALL windows across ALL workspaces for degenerate / NaN / zero dimensions.
  degenerate_windows="$(jq '
    def bad_num: (. == null) or (type != "number") or isnan or isinfinite or (. <= 0);
    [.[] | select(
      (.layout.window_size[0] | bad_num) or
      (.layout.window_size[1] | bad_num) or
      (.layout.tile_size[0] | bad_num) or
      (.layout.tile_size[1] | bad_num)
    )] | length
  ' <<<"$windows_json")"
  if (( degenerate_windows > 0 )); then
    degenerate_detail="$(jq -c '
      def bad_num: (. == null) or (type != "number") or isnan or isinfinite or (. <= 0);
      [.[] | select(
        (.layout.window_size[0] | bad_num) or
        (.layout.window_size[1] | bad_num) or
        (.layout.tile_size[0] | bad_num) or
        (.layout.tile_size[1] | bad_num)
      ) | {id, app_id, workspace_id, layout}]
    ' <<<"$windows_json")"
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

  # Detect live Wayland display socket for non-intrusive multi-monitor grim capture.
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

  if command -v grim >/dev/null 2>&1 && [[ -n "$detected_wayland" ]]; then
    command -v file >/dev/null 2>&1 || fail "file utility is required to validate grim screenshots"

    audit_entries_file="$WORK_TMP/output_audits.jsonl"
    : > "$audit_entries_file"
    all_visual_violations=()

    # Enumerate EVERY enabled output (sorted deterministically).
    mapfile -t enabled_outputs < <(
      jq -r '
        to_entries
        | map(select(.value.logical != null))
        | sort_by(.key)[]
        | .value as $o
        | ($o.modes[$o.current_mode]) as $m
        | ($o.logical.transform // "Normal") as $t
        | (if ($t == "90" or $t == "270" or $t == "Flipped90" or $t == "Flipped270")
           then "\($m.height)\t\($m.width)"
           else "\($m.width)\t\($m.height)" end) as $phys
        | "\(.key)\t\($o.logical.width)\t\($o.logical.height)\t\($o.logical.scale)\t\($phys)"
      ' <<<"$outputs_json"
    )

    for row in "${enabled_outputs[@]}"; do
      IFS=$'\t' read -r out_name log_w log_h out_scale exp_w exp_h <<<"$row"
      slug="$(printf '%s' "$out_name" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9._-' '-')"
      slug="${slug#-}"
      slug="${slug%-}"
      out_png="$OUT_DIR/aspen3-${slug}.png"
      rm -f "$out_png"

      if ! WAYLAND_DISPLAY="$detected_wayland" grim -o "$out_name" "$out_png" >/dev/null 2>&1; then
        fail "grim capture failed on WAYLAND_DISPLAY=$detected_wayland output=$out_name"
      fi
      [[ -s "$out_png" ]] || fail "grim produced empty screenshot at $out_png"

      shot_file_info="$(file -b "$out_png")"
      if [[ "$shot_file_info" != *"PNG image data"* ]]; then
        fail "grim output for $out_name is not valid PNG image data: $shot_file_info"
      fi

      dims_pair="$(awk 'match($0, /[0-9]+[[:space:]]*x[[:space:]]*[0-9]+/) {
        s = substr($0, RSTART, RLENGTH);
        gsub(/[[:space:]]/, "", s);
        sub(/x/, " ", s);
        print s;
        exit
      }' <<<"$shot_file_info")"
      [[ -n "$dims_pair" ]] || fail "could not parse PNG dimensions for $out_name: $shot_file_info"
      read -r shot_w shot_h <<<"$dims_pair"

      if (( shot_w <= 0 || shot_h <= 0 )); then
        fail "invalid screenshot dimensions ${shot_w}x${shot_h} on $out_name"
      fi

      # Allow <= 4px rounding tolerance for fractional output scaling (e.g. eDP-1 1462x914@1.75x -> 2560x1599 vs 2560x1600).
      dw=$(( shot_w - exp_w ))
      dh=$(( shot_h - exp_h ))
      (( dw < 0 )) && dw=$(( -dw ))
      (( dh < 0 )) && dh=$(( -dh ))
      if (( dw > 4 || dh > 4 )); then
        fail "screenshot dimensions ${shot_w}x${shot_h} do not match $out_name physical mode ${exp_w}x${exp_h}"
      fi

      visual_json="null"
      if [[ "$visual_auditor_ready" == "true" ]]; then
        visual_json="$("$jdk_bin/java" -cp "$audit_class_dir" DesktopVisualAudit \
          "$out_png" "$log_w" "$log_h" "$out_scale" "$live_bar_thickness" "$live_expect_flush")" \
          || fail "DesktopVisualAudit crashed on $out_name ($out_png)"

        mapfile -t out_viols < <(jq -r '.violations[]?' <<<"$visual_json")
        for v in "${out_viols[@]}"; do
          [[ -n "$v" ]] || continue
          all_visual_violations+=("${out_name}: ${v}")
          warn "visual violation on ${out_name}: ${v}"
        done
      fi

      jq -cn \
        --arg output "$out_name" \
        --arg path "$out_png" \
        --argjson logical_width "$log_w" \
        --argjson logical_height "$log_h" \
        --argjson scale "$out_scale" \
        --argjson width "$shot_w" \
        --argjson height "$shot_h" \
        --argjson visual_audit "$visual_json" \
        '{
          output: $output,
          path: $path,
          logical_width: $logical_width,
          logical_height: $logical_height,
          scale: $scale,
          width: $width,
          height: $height,
          visual_audit: $visual_audit
        }' >> "$audit_entries_file"

      if [[ "$out_name" == "$primary_output" ]]; then
        screenshot_path="$out_png"
        screenshot_width="$shot_w"
        screenshot_height="$shot_h"
        screenshot_status="pass"
      fi
    done

    output_audits_json="$(jq -sc . "$audit_entries_file")"
    visual_violation_count="${#all_visual_violations[@]}"
    if (( visual_violation_count > 0 )); then
      visual_violations_json="$(printf '%s\n' "${all_visual_violations[@]}" | jq -R . | jq -sc .)"
    fi
  fi
fi

strict_live_bool="false"
if [[ "$STRICT_LIVE" == "1" ]]; then
  strict_live_bool="true"
fi

# Emit ONE compact JSON object to stdout
jq -cn \
  --arg stage "aspen3-desktop-ui" \
  --arg status "pass" \
  --argjson strict_live "$strict_live_bool" \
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
  --arg bar_budget_parity "$bar_budget_parity" \
  --arg rio_config_parity "$rio_config_parity" \
  --arg braun_wallpaper_nix "$braun_wallpaper_nix" \
  --arg braun_wallpaper_disk "$braun_wallpaper_disk" \
  --arg niri_config_validate "$niri_config_validate" \
  --arg rex_svc "$rex_service_state" \
  --arg noctalia_proc "$noctalia_process_state" \
  --arg noctalia_pid "$noctalia_pid" \
  --arg noctalia_cfg_val "$noctalia_config_validate" \
  --arg live_rex_fleet_luau "$live_rex_fleet_luau" \
  --arg rex_niri_daemon_svc "$rex_niri_daemon_state" \
  --argjson journal_fatal_errors "$journal_fatal_errors" \
  --argjson journal_fatal_samples "$journal_fatal_samples_json" \
  --arg screenshot_status "$screenshot_status" \
  --arg screenshot_path "$screenshot_path" \
  --argjson screenshot_width "$screenshot_width" \
  --argjson screenshot_height "$screenshot_height" \
  --argjson output_audits "$output_audits_json" \
  --argjson visual_violation_count "$visual_violation_count" \
  --argjson visual_violations "$visual_violations_json" \
  --argjson deployed_drift_count "$deployed_drift_count" \
  --argjson deployed_drift "$deployed_drift_json" \
  '{
    stage: $stage,
    status: $status,
    strict_live: $strict_live,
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
    bar_budget_parity: $bar_budget_parity,
    rio_config_parity: $rio_config_parity,
    braun_wallpaper_nix: $braun_wallpaper_nix,
    braun_wallpaper_disk: $braun_wallpaper_disk,
    niri_config_validate: $niri_config_validate,
    services: {
      rex: $rex_svc,
      noctalia: $noctalia_proc,
      rex_niri_daemon: $rex_niri_daemon_svc
    },
    noctalia: {
      process: $noctalia_proc,
      pid: (if $noctalia_pid == "" then null else ($noctalia_pid | tonumber) end),
      config_validate: $noctalia_cfg_val,
      live_rex_fleet_luau: (if $live_rex_fleet_luau == "" then null else $live_rex_fleet_luau end)
    },
    journal_fatal_errors: $journal_fatal_errors,
    journal_fatal_samples: $journal_fatal_samples,
    screenshot: {
      status: $screenshot_status,
      path: (if $screenshot_path == "" then null else $screenshot_path end),
      width: $screenshot_width,
      height: $screenshot_height
    },
    output_audits: $output_audits,
    visual_violation_count: $visual_violation_count,
    visual_violations: $visual_violations,
    deployed_drift_count: $deployed_drift_count,
    deployed_drift: $deployed_drift
  }'

if [[ "$STRICT_LIVE" == "1" ]]; then
  strict_failures=()
  if [[ "$live_niri" == "true" && "$noctalia_process_state" != "running" ]]; then
    strict_failures+=("noctalia process is not running")
  fi
  if [[ "$noctalia_config_validate" == "fail" ]]; then
    strict_failures+=("noctalia config validate failed")
  fi
  if (( journal_fatal_errors > 0 )); then
    strict_failures+=("$journal_fatal_errors fatal noctalia/niri journal error(s)")
  fi
  if (( visual_violation_count > 0 )); then
    strict_failures+=("$visual_violation_count pixel visual violation(s)")
  fi
  if (( deployed_drift_count > 0 )); then
    strict_failures+=("$deployed_drift_count live-vs-repo config drift item(s)")
  fi
  if (( ${#strict_failures[@]} > 0 )); then
    fail "ASPEN3_STRICT_LIVE=1 failed: $(IFS='; '; echo "${strict_failures[*]}")"
  fi
fi
