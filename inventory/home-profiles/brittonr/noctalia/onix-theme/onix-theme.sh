# onix-theme: zero-rebuild live theme, density, and shader switcher for Onix.
#
# Usage:
#   onix-theme apply [--pack <id>] [--mode dark|light] [--density compact|studio|zen]
#                    [--shader none|subtle-grain|crt-lottes] [--source <tag>]
#                    [--no-notify-daemon] [<pack>]
#   onix-theme pick
#   onix-theme next [--source <tag>] [--no-notify-daemon]
#   onix-theme toggle-mode [--source <tag>] [--no-notify-daemon]
#   onix-theme density <compact|studio|zen> [--source <tag>] [--no-notify-daemon]
#   onix-theme shader <none|subtle-grain|crt-lottes> [--source <tag>] [--no-notify-daemon]
#   onix-theme status [--json]
#   onix-theme list

config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
state_home="${XDG_STATE_HOME:-$HOME/.local/state}"

themes_user_dir="${ONIX_THEMES_DIR:-$data_home/onix-themes}"
themes_store_dir="${ONIX_THEMES_STORE_DIR:-}"
rio_shaders_store_dir="${ONIX_RIO_SHADERS_STORE_DIR:-}"
state_file="${ONIX_THEME_STATE_FILE:-$state_home/onix-theme/state.json}"
current_dir="$config_home/onix-theme"
current_link="$current_dir/current"

PACKS=(op-xy op-1-field braun-tp1 e-ink-focus kanagawa tokyo-night)

usage() {
  cat <<'EOF'
usage: onix-theme apply [--pack <id>] [--mode dark|light] [--density compact|studio|zen]
                        [--shader none|subtle-grain|crt-lottes] [--source <tag>]
                        [--no-notify-daemon] [<pack>]
       onix-theme pick
       onix-theme next [--source <tag>] [--no-notify-daemon]
       onix-theme toggle-mode [--source <tag>] [--no-notify-daemon]
       onix-theme density <compact|studio|zen> [--source <tag>] [--no-notify-daemon]
       onix-theme shader <none|subtle-grain|crt-lottes> [--source <tag>] [--no-notify-daemon]
       onix-theme status [--json]
       onix-theme list
EOF
}

die_usage() {
  echo "onix-theme: $1" >&2
  usage >&2
  exit 2
}

die_err() {
  echo "onix-theme: $1" >&2
  exit 1
}

validate_pack() {
  case "$1" in
    op-xy | op-1-field | braun-tp1 | e-ink-focus | kanagawa | tokyo-night) return 0 ;;
    *) return 1 ;;
  esac
}

validate_mode() {
  case "$1" in
    dark | light) return 0 ;;
    *) return 1 ;;
  esac
}

validate_density() {
  case "$1" in
    compact | studio | zen) return 0 ;;
    *) return 1 ;;
  esac
}

validate_shader() {
  case "$1" in
    none | subtle-grain | crt-lottes) return 0 ;;
    *) return 1 ;;
  esac
}

validate_source() {
  local raw="$1"
  [[ "$raw" =~ ^[a-z0-9_][a-z0-9_-]{0,31}$ ]]
}

default_mode_for_pack() {
  case "$1" in
    op-1-field | e-ink-focus) echo "light" ;;
    *) echo "dark" ;;
  esac
}

pair_for_pack() {
  local pack="$1"
  local pack_dir pair=""
  if pack_dir="$(resolve_pack_dir "$pack" 2>/dev/null)" && [ -r "$pack_dir/tokens.json" ]; then
    pair="$(jq -r '.pair // empty' "$pack_dir/tokens.json" 2>/dev/null || true)"
  fi
  if [ -n "$pair" ] && validate_pack "$pair"; then
    echo "$pair"
    return 0
  fi
  case "$pack" in
    op-xy) echo "op-1-field" ;;
    op-1-field) echo "op-xy" ;;
    braun-tp1) echo "op-1-field" ;;
    e-ink-focus) echo "op-xy" ;;
    kanagawa) echo "op-1-field" ;;
    tokyo-night) echo "op-1-field" ;;
    *) echo "op-1-field" ;;
  esac
}

label_for_pack() {
  local pack="$1"
  local pack_dir label=""
  if pack_dir="$(resolve_pack_dir "$pack" 2>/dev/null)" && [ -r "$pack_dir/tokens.json" ]; then
    label="$(jq -r '.label // empty' "$pack_dir/tokens.json" 2>/dev/null || true)"
  fi
  if [ -n "$label" ]; then
    echo "$label"
    return 0
  fi
  case "$pack" in
    op-xy) echo "OP-XY" ;;
    op-1-field) echo "OP-1 Field" ;;
    braun-tp1) echo "Braun TP1" ;;
    e-ink-focus) echo "E-Ink Focus" ;;
    kanagawa) echo "Kanagawa" ;;
    tokyo-night) echo "Tokyo Night" ;;
    *) echo "$pack" ;;
  esac
}

resolve_pack_dir() {
  local pack="$1"
  if [ -d "$themes_user_dir/$pack" ]; then
    printf '%s\n' "$themes_user_dir/$pack"
    return 0
  fi
  if [ -n "$themes_store_dir" ] && [ -d "$themes_store_dir/$pack" ]; then
    printf '%s\n' "$themes_store_dir/$pack"
    return 0
  fi
  return 1
}

resolve_shader_file() {
  local shader="$1"
  local user_path="$config_home/rio/shaders/${shader}.slangp"
  if [ -r "$user_path" ]; then
    printf '%s\n' "$user_path"
    return 0
  fi
  if [ -n "$rio_shaders_store_dir" ] && [ -r "$rio_shaders_store_dir/${shader}.slangp" ]; then
    printf '%s\n' "$rio_shaders_store_dir/${shader}.slangp"
    return 0
  fi
  printf '%s\n' "$user_path"
}

read_state_json() {
  if [ -s "$state_file" ] && jq -e '
    type == "object"
    and (.pack | type == "string")
    and (.mode | type == "string")
    and (.density | type == "string")
    and (.shader | type == "string")
  ' "$state_file" >/dev/null 2>&1; then
    local p m d s src
    p="$(jq -r '.pack' "$state_file")"
    m="$(jq -r '.mode' "$state_file")"
    d="$(jq -r '.density' "$state_file")"
    s="$(jq -r '.shader' "$state_file")"
    src="$(jq -r '.source // "default"' "$state_file")"
    if validate_pack "$p" && validate_mode "$m" && validate_density "$d" && validate_shader "$s" && validate_source "$src"; then
      cat "$state_file"
      return 0
    fi
  fi
  jq -n -c '{
    pack: "op-xy",
    mode: "dark",
    density: "studio",
    shader: "none",
    source: "default",
    updated_at: 0
  }'
}

atomic_write_file() {
  local target="$1"
  local mode="$2"
  local content="$3"
  local dir base tmp
  dir="$(dirname "$target")"
  base="$(basename "$target")"
  mkdir -p "$dir"
  tmp="$(umask 077 && mktemp "$dir/.${base}.tmp.XXXXXX")"
  printf '%s' "$content" >"$tmp"
  chmod "$mode" "$tmp"
  mv -f "$tmp" "$target"
}

atomic_copy_file() {
  local src="$1"
  local target="$2"
  local mode="$3"
  local dir base tmp
  dir="$(dirname "$target")"
  base="$(basename "$target")"
  mkdir -p "$dir"
  tmp="$(umask 077 && mktemp "$dir/.${base}.tmp.XXXXXX")"
  cp "$src" "$tmp"
  chmod "$mode" "$tmp"
  mv -f "$tmp" "$target"
}

atomic_symlink() {
  local dest="$1"
  local link_path="$2"
  local dir base tmp
  dir="$(dirname "$link_path")"
  base="$(basename "$link_path")"
  mkdir -p "$dir"
  tmp="$(mktemp -u "$dir/.${base}.link.XXXXXX")"
  ln -s "$dest" "$tmp"
  mv -Tf "$tmp" "$link_path"
}

update_niri() {
  local pack_dir="$1"
  local density="$2"
  local niri_gaps
  case "$density" in
    compact) niri_gaps=4 ;;
    studio) niri_gaps=8 ;;
    zen) niri_gaps=16 ;;
    *) niri_gaps=8 ;;
  esac

  local niri_src="$pack_dir/niri-theme.kdl"
  local niri_dst="$config_home/niri/onix-theme.kdl"
  if [ -r "$niri_src" ]; then
    local rendered
    rendered="$(sed "s/^[[:space:]]*gaps[[:space:]]\+[0-9]\+/    gaps ${niri_gaps}/" "$niri_src")"
    atomic_write_file "$niri_dst" 644 "${rendered}"$'\n'
  fi

  if [ -n "${NIRI_SOCKET:-}" ] && command -v niri >/dev/null 2>&1; then
    timeout 1 niri msg action load-config-file >/dev/null 2>&1 || true
  fi
}

update_noctalia() {
  local pack="$1"
  local mode="$2"
  local density="$3"
  local pack_dir="$4"

  if [ -z "${WAYLAND_DISPLAY:-}" ] || ! command -v noctalia >/dev/null 2>&1; then
    return 0
  fi
  if ! timeout 0.5 noctalia msg theme-mode-get >/dev/null 2>&1; then
    return 0
  fi

  local wallpaper_path="$data_home/wallpapers/onix-${pack}.png"
  if [ ! -r "$wallpaper_path" ] && [ -r "$pack_dir/wallpaper.png" ]; then
    wallpaper_path="$pack_dir/wallpaper.png"
  fi

  timeout 1 noctalia msg color-scheme-set custom "$pack" >/dev/null 2>&1 || true
  timeout 1 noctalia msg theme-mode-set "$mode" >/dev/null 2>&1 || true
  if [ -r "$wallpaper_path" ]; then
    timeout 1 noctalia msg wallpaper-set "$wallpaper_path" >/dev/null 2>&1 || true
  fi
  timeout 1 noctalia msg templates-apply >/dev/null 2>&1 || true

  if [ "$density" = "zen" ]; then
    timeout 1 noctalia msg bar-hide >/dev/null 2>&1 || true
  else
    timeout 1 noctalia msg bar-show >/dev/null 2>&1 || true
  fi

  timeout 1 noctalia msg plugin "brittonr/rex-fleet:bar" all refresh >/dev/null 2>&1 || true
}

update_rio() {
  local pack_dir="$1"
  local density="$2"
  local shader="$3"

  local rio_theme_src="$pack_dir/rio-theme.toml"
  local rio_current_theme="$config_home/rio/themes/current.toml"
  if [ -r "$rio_theme_src" ]; then
    atomic_copy_file "$rio_theme_src" "$rio_current_theme" 644
  fi

  local rio_cfg="$config_home/rio/config.toml"
  if [ ! -r "$rio_cfg" ]; then
    return 0
  fi

  local rio_font_size rio_margin rio_backend shader_path
  case "$density" in
    compact)
      rio_font_size=11
      rio_margin=8
      ;;
    studio)
      rio_font_size=12
      rio_margin=14
      ;;
    zen)
      rio_font_size=13
      rio_margin=24
      ;;
    *)
      rio_font_size=12
      rio_margin=14
      ;;
  esac

  if [ "$shader" = "none" ]; then
    rio_backend="Vulkan"
    shader_path=""
  else
    rio_backend="Webgpu"
    shader_path="$(resolve_shader_file "$shader")"
  fi

  local tmp
  tmp="$(umask 077 && mktemp "$config_home/rio/.config.toml.tmp.XXXXXX")"
  awk \
    -v margin="$rio_margin" \
    -v font_size="$rio_font_size" \
    -v backend="$rio_backend" \
    -v shader_path="$shader_path" \
    -v theme_file="$rio_theme_src" '
    function print_theme_colors(    line, in_c) {
      if (theme_file == "") {
        return
      }
      in_c = 0
      while ((getline line < theme_file) > 0) {
        if (line ~ /^\[colors\][[:space:]]*$/) {
          in_c = 1
          continue
        }
        if (in_c && line ~ /^\[/) {
          break
        }
        if (in_c) {
          print line
        }
      }
      close(theme_file)
    }
    BEGIN {
      section = ""
      in_filters = 0
      skip_colors = 0
      saw_colors = 0
    }
    /^\[/ {
      if (skip_colors) {
        skip_colors = 0
      }
      in_filters = 0
      section = $0
      gsub(/[[:space:]]+$/, "", section)
      if (section == "[colors]") {
        saw_colors = 1
        print "[colors]"
        print_theme_colors()
        skip_colors = 1
        next
      }
      print $0
      next
    }
    skip_colors { next }
    section == "" && /^[[:space:]]*margin[[:space:]]*=/ {
      print "margin = [" margin "]"
      next
    }
    section == "[fonts]" && /^[[:space:]]*size[[:space:]]*=/ {
      print "size = " font_size
      next
    }
    section == "[renderer]" && in_filters {
      if ($0 ~ /\]/) {
        in_filters = 0
      }
      next
    }
    section == "[renderer]" && /^[[:space:]]*filters[[:space:]]*=/ {
      if ($0 !~ /\]/) {
        in_filters = 1
      }
      next
    }
    section == "[renderer]" && /^[[:space:]]*backend[[:space:]]*=/ {
      print "backend = \"" backend "\""
      if (shader_path != "") {
        print "filters = [\"" shader_path "\"]"
      }
      next
    }
    { print }
    END {
      if (!saw_colors && theme_file != "") {
        print ""
        print "[colors]"
        print_theme_colors()
      }
    }
  ' "$rio_cfg" >"$tmp"

  chmod 644 "$tmp"
  mv -f "$tmp" "$rio_cfg"
}

update_helix() {
  local pack_dir="$1"
  local helix_src="$pack_dir/helix.toml"
  local helix_dst="$config_home/helix/themes/onix-current.toml"

  if [ -r "$helix_src" ]; then
    atomic_copy_file "$helix_src" "$helix_dst" 644
  fi

  if [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || [ "${ONIX_THEME_SIGNAL_HELIX:-0}" = "1" ]; then
    local uid pid comm
    uid="$(id -u)"
    for p in /proc/[0-9]*; do
      [ -r "$p/comm" ] || continue
      if [ "$(stat -c %u "$p" 2>/dev/null || echo -1)" != "$uid" ]; then
        continue
      fi
      read -r comm <"$p/comm" 2>/dev/null || continue
      case "$comm" in
        hx | .hx-wrapped)
          pid="${p#/proc/}"
          kill -USR1 "$pid" 2>/dev/null || true
          ;;
      esac
    done
  fi
}

update_cli_consumers() {
  atomic_symlink "$current_link/fuzzel.ini" "$config_home/fuzzel/fuzzel.ini"
  atomic_symlink "$current_link/btop.theme" "$config_home/btop/themes/onix-current.theme"
}

update_gtk_dconf() {
  local mode="$1"
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] || ! command -v dconf >/dev/null 2>&1; then
    return 0
  fi
  if [ "$mode" = "light" ]; then
    timeout 1 dconf write /org/gnome/desktop/interface/color-scheme "'prefer-light'" >/dev/null 2>&1 || true
  else
    timeout 1 dconf write /org/gnome/desktop/interface/color-scheme "'prefer-dark'" >/dev/null 2>&1 || true
  fi
}

notify_daemon() {
  local pack="$1"
  local mode="$2"
  local density="$3"
  local shader="$4"
  local mesh_port="${REX_NIRI_PORT_MESH_PORT:-18080}"

  if [[ ! "$mesh_port" =~ ^[0-9]+$ ]] || ((mesh_port < 1 || mesh_port > 65535)); then
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    return 0
  fi

  local payload
  payload="$(jq -n -c \
    --arg pack "$pack" \
    --arg mode "$mode" \
    --arg density "$density" \
    --arg shader "$shader" \
    '{pack: $pack, mode: $mode, density: $density, shader: $shader, source: "desktop"}')"

  curl -sf --max-time 1 \
    -X POST "http://127.0.0.1:${mesh_port}/api/action/theme" \
    -H 'Content-Type: application/json' \
    -H 'X-Rex-Cockpit: 1' \
    -H "Origin: http://127.0.0.1:${mesh_port}" \
    --data-binary "$payload" >/dev/null 2>&1 || true
}

cmd_apply() {
  local req_pack="" req_mode="" req_density="" req_shader="" req_source="desktop"
  local notify=true

  while [ $# -gt 0 ]; do
    case "$1" in
      --pack)
        [ $# -ge 2 ] || die_usage "--pack requires a value"
        req_pack="$2"
        shift 2
        ;;
      --mode)
        [ $# -ge 2 ] || die_usage "--mode requires a value"
        req_mode="$2"
        shift 2
        ;;
      --density)
        [ $# -ge 2 ] || die_usage "--density requires a value"
        req_density="$2"
        shift 2
        ;;
      --shader)
        [ $# -ge 2 ] || die_usage "--shader requires a value"
        req_shader="$2"
        shift 2
        ;;
      --source)
        [ $# -ge 2 ] || die_usage "--source requires a value"
        req_source="$2"
        shift 2
        ;;
      --no-notify-daemon)
        notify=false
        shift
        ;;
      -*)
        die_usage "unknown option for apply: $1"
        ;;
      *)
        if [ -n "$req_pack" ]; then
          die_usage "unexpected extra argument: $1"
        fi
        req_pack="$1"
        shift
        ;;
    esac
  done

  local cur_json cur_pack cur_mode cur_density cur_shader prev_updated_at
  cur_json="$(read_state_json)"
  cur_pack="$(jq -r '.pack' <<<"$cur_json")"
  cur_mode="$(jq -r '.mode' <<<"$cur_json")"
  cur_density="$(jq -r '.density' <<<"$cur_json")"
  cur_shader="$(jq -r '.shader' <<<"$cur_json")"
  prev_updated_at="$(jq -r '.updated_at // 0' <<<"$cur_json")"

  local pack mode density shader source
  if [ -n "$req_pack" ]; then
    pack="$req_pack"
  else
    pack="$cur_pack"
  fi
  validate_pack "$pack" || die_usage "invalid pack '$pack' (allowed: ${PACKS[*]})"

  if [ -n "$req_mode" ]; then
    mode="$req_mode"
  elif [ -n "$req_pack" ]; then
    mode="$(default_mode_for_pack "$pack")"
  else
    mode="$cur_mode"
  fi
  validate_mode "$mode" || die_usage "invalid mode '$mode' (allowed: dark, light)"

  density="${req_density:-$cur_density}"
  validate_density "$density" || die_usage "invalid density '$density' (allowed: compact, studio, zen)"

  shader="${req_shader:-$cur_shader}"
  validate_shader "$shader" || die_usage "invalid shader '$shader' (allowed: none, subtle-grain, crt-lottes)"

  source="$req_source"
  validate_source "$source" || die_usage "invalid source '$source' (allowed: [a-z0-9_-], 1..32 chars, no leading '-')"

  local pack_dir
  pack_dir="$(resolve_pack_dir "$pack")" || die_err "theme pack '$pack' not found in '$themes_user_dir'"

  local now_ts updated_at
  now_ts="$(date +%s)"
  if [ "$now_ts" -le "$prev_updated_at" ]; then
    updated_at=$((prev_updated_at + 1))
  else
    updated_at="$now_ts"
  fi

  local next_json
  next_json="$(jq -n \
    --arg pack "$pack" \
    --arg mode "$mode" \
    --arg density "$density" \
    --arg shader "$shader" \
    --arg source "$source" \
    --argjson updated_at "$updated_at" \
    '{pack: $pack, mode: $mode, density: $density, shader: $shader, source: $source, updated_at: $updated_at}')"

  # 1. Persist canonical state atomically (0600, matching rex-niri theme_sync.rs).
  atomic_write_file "$state_file" 600 "${next_json}"$'\n'

  # 2. Atomically swap ~/.config/onix-theme/current symlink -> pack bundle.
  atomic_symlink "$pack_dir" "$current_link"

  # 3. Propagate to live desktop consumers (best-effort, non-fatal when headless).
  update_niri "$pack_dir" "$density"
  update_rio "$pack_dir" "$density" "$shader"
  update_helix "$pack_dir"
  update_cli_consumers
  update_gtk_dconf "$mode"
  update_noctalia "$pack" "$mode" "$density" "$pack_dir"

  # 4. Notify rex-niri Port Mesh daemon for live Desktop <-> Pixel sync.
  if [ "$notify" = true ]; then
    notify_daemon "$pack" "$mode" "$density" "$shader"
  fi

  printf 'applied pack=%s mode=%s density=%s shader=%s source=%s\n' \
    "$pack" "$mode" "$density" "$shader" "$source"
}

cmd_next() {
  local extra_args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-notify-daemon)
        extra_args+=("$1")
        shift
        ;;
      --source)
        [ $# -ge 2 ] || die_usage "--source requires a value"
        extra_args+=("$1" "$2")
        shift 2
        ;;
      *)
        die_usage "unknown argument for next: $1"
        ;;
    esac
  done

  local cur_pack idx next_idx next_pack
  cur_pack="$(read_state_json | jq -r '.pack')"
  next_idx=0
  for idx in "${!PACKS[@]}"; do
    if [ "${PACKS[$idx]}" = "$cur_pack" ]; then
      next_idx=$(((idx + 1) % ${#PACKS[@]}))
      break
    fi
  done
  next_pack="${PACKS[$next_idx]}"
  cmd_apply --pack "$next_pack" "${extra_args[@]}"
}

cmd_toggle_mode() {
  local extra_args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-notify-daemon)
        extra_args+=("$1")
        shift
        ;;
      --source)
        [ $# -ge 2 ] || die_usage "--source requires a value"
        extra_args+=("$1" "$2")
        shift 2
        ;;
      *)
        die_usage "unknown argument for toggle-mode: $1"
        ;;
    esac
  done

  local cur_pack paired_pack
  cur_pack="$(read_state_json | jq -r '.pack')"
  paired_pack="$(pair_for_pack "$cur_pack")"
  cmd_apply --pack "$paired_pack" "${extra_args[@]}"
}

cmd_density() {
  [ $# -ge 1 ] || die_usage "density requires <compact|studio|zen>"
  local density="$1"
  shift
  validate_density "$density" || die_usage "invalid density '$density' (allowed: compact, studio, zen)"

  local extra_args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-notify-daemon)
        extra_args+=("$1")
        shift
        ;;
      --source)
        [ $# -ge 2 ] || die_usage "--source requires a value"
        extra_args+=("$1" "$2")
        shift 2
        ;;
      *)
        die_usage "unknown argument for density: $1"
        ;;
    esac
  done

  cmd_apply --density "$density" "${extra_args[@]}"
}

cmd_shader() {
  [ $# -ge 1 ] || die_usage "shader requires <none|subtle-grain|crt-lottes>"
  local shader="$1"
  shift
  validate_shader "$shader" || die_usage "invalid shader '$shader' (allowed: none, subtle-grain, crt-lottes)"

  local extra_args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-notify-daemon)
        extra_args+=("$1")
        shift
        ;;
      --source)
        [ $# -ge 2 ] || die_usage "--source requires a value"
        extra_args+=("$1" "$2")
        shift 2
        ;;
      *)
        die_usage "unknown argument for shader: $1"
        ;;
    esac
  done

  cmd_apply --shader "$shader" "${extra_args[@]}"
}

cmd_status() {
  local as_json=false
  case "${1:-}" in
    --json) as_json=true ;;
    "") ;;
    *) die_usage "unknown argument for status: $1" ;;
  esac

  local cur_json
  cur_json="$(read_state_json)"
  if [ "$as_json" = true ]; then
    jq -c --argjson available '["op-xy","op-1-field","braun-tp1","e-ink-focus","kanagawa","tokyo-night"]' \
      '. + {available_packs: $available}' <<<"$cur_json"
    return 0
  fi

  jq -r '"pack=\(.pack) mode=\(.mode) density=\(.density) shader=\(.shader) source=\(.source)"' <<<"$cur_json"
}

cmd_list() {
  local cur_pack p mode pair label marker
  cur_pack="$(read_state_json | jq -r '.pack')"
  for p in "${PACKS[@]}"; do
    mode="$(default_mode_for_pack "$p")"
    pair="$(pair_for_pack "$p")"
    label="$(label_for_pack "$p")"
    marker=" "
    [ "$p" != "$cur_pack" ] || marker="*"
    printf '%s %-12s [%-5s]  %-12s  (pair: %s)\n' "$marker" "$p" "$mode" "$label" "$pair"
  done
}

cmd_pick() {
  command -v fuzzel >/dev/null 2>&1 || die_err "fuzzel is required for interactive pick"

  local cur_json cur_pack cur_density cur_shader
  cur_json="$(read_state_json)"
  cur_pack="$(jq -r '.pack' <<<"$cur_json")"
  cur_density="$(jq -r '.density' <<<"$cur_json")"
  cur_shader="$(jq -r '.shader' <<<"$cur_json")"

  local menu="" p mode label mark d s
  for p in "${PACKS[@]}"; do
    mode="$(default_mode_for_pack "$p")"
    label="$(label_for_pack "$p")"
    mark=" "
    [ "$p" != "$cur_pack" ] || mark="*"
    menu+="$(printf 'pack:%s\t%s [%s] %s (%s)\n' "$p" "$mark" "$mode" "$label" "$p")"$'\n'
  done

  for d in compact studio zen; do
    mark=" "
    [ "$d" != "$cur_density" ] || mark="*"
    menu+="$(printf 'density:%s\t%s [density] %s\n' "$d" "$mark" "$d")"$'\n'
  done

  for s in none subtle-grain crt-lottes; do
    mark=" "
    [ "$s" != "$cur_shader" ] || mark="*"
    menu+="$(printf 'shader:%s\t%s [shader] %s\n' "$s" "$mark" "$s")"$'\n'
  done

  local choice
  choice="$(printf '%s' "$menu" | fuzzel --dmenu --prompt 'theme › ' --with-nth=2 --match-nth=2 --accept-nth=1 --width 52 --lines 12 || true)"
  [ -n "$choice" ] || return 0

  case "$choice" in
    pack:*) cmd_apply --pack "${choice#pack:}" ;;
    density:*) cmd_density "${choice#density:}" ;;
    shader:*) cmd_shader "${choice#shader:}" ;;
    *) return 0 ;;
  esac
}

command="${1:-}"
[ $# -eq 0 ] || shift
case "$command" in
  apply) cmd_apply "$@" ;;
  pick) cmd_pick "$@" ;;
  next) cmd_next "$@" ;;
  toggle-mode) cmd_toggle_mode "$@" ;;
  density) cmd_density "$@" ;;
  shader) cmd_shader "$@" ;;
  status) cmd_status "$@" ;;
  list) cmd_list "$@" ;;
  -h | --help | "") usage ;;
  *) die_usage "unknown command '$command'" ;;
esac
