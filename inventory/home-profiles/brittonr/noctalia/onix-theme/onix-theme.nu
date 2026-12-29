#!/usr/bin/env nu
# onix-theme: zero-rebuild live theme, density, and shader switcher for Onix.
#
# Pure Nushell (zero bash, zero Python). Reads the unified 11-pack design-token
# catalog (`catalog.json`) compiled from `design-tokens.ncl`, updates canonical
# theme state atomically (0600), hot-reloads Niri, Rio (colors/density/WebGPU
# shaders), Helix, Fuzzel, btop, GTK/dconf/gsettings, and Noctalia, and syncs
# live with Pixel via rex-niri's `/api/action/theme` endpoint.
#
# Usage:
#   onix-theme apply [--pack <id>] [--mode dark|light] [--density compact|studio|zen]
#                    [--shader none|subtle-grain|crt-lottes] [--source <tag>]
#                    [--no-notify-daemon] [--quiet] [<pack>]
#   onix-theme pick [--quiet]
#   onix-theme next [--source <tag>] [--no-notify-daemon] [--quiet]
#   onix-theme toggle-mode [--source <tag>] [--no-notify-daemon] [--quiet]
#   onix-theme toggle [--source <tag>] [--no-notify-daemon] [--quiet]
#   onix-theme density <compact|studio|zen> [--source <tag>] [--no-notify-daemon] [--quiet]
#   onix-theme shader <none|subtle-grain|crt-lottes> [--source <tag>] [--no-notify-daemon] [--quiet]
#   onix-theme status [--json]
#   onix-theme list [--json]
#   onix-theme seed [--quiet]

const FALLBACK_PACK_ORDER = [
  "op-xy"
  "op-1-field"
  "braun-tp1"
  "e-ink-focus"
  "kanagawa"
  "tokyo-night"
  "onix-obsidian"
  "catppuccin-mocha"
  "gruvbox-dark"
  "nord"
  "rose-pine"
]

const FALLBACK_PACK_META = {
  "op-xy": { mode: "dark", pair: "op-1-field", label: "OP-XY" }
  "op-1-field": { mode: "light", pair: "op-xy", label: "OP-1 Field" }
  "braun-tp1": { mode: "dark", pair: "op-1-field", label: "Braun TP1" }
  "e-ink-focus": { mode: "light", pair: "op-xy", label: "E-Ink Focus" }
  "kanagawa": { mode: "dark", pair: "op-1-field", label: "Kanagawa" }
  "tokyo-night": { mode: "dark", pair: "op-1-field", label: "Tokyo Night" }
  "onix-obsidian": { mode: "dark", pair: "op-1-field", label: "Onix Obsidian" }
  "catppuccin-mocha": { mode: "dark", pair: "op-1-field", label: "Catppuccin Mocha" }
  "gruvbox-dark": { mode: "dark", pair: "op-1-field", label: "Gruvbox Dark" }
  "nord": { mode: "dark", pair: "op-1-field", label: "Nord" }
  "rose-pine": { mode: "dark", pair: "op-1-field", label: "Rose Pine" }
}

const MODES = ["dark", "light"]
const DENSITIES = ["compact", "studio", "zen"]
const SHADERS = ["none", "subtle-grain", "crt-lottes"]

def usage-text []: nothing -> string {
  [
    "usage: onix-theme apply [--pack <id>] [--mode dark|light] [--density compact|studio|zen]"
    "                        [--shader none|subtle-grain|crt-lottes] [--source <tag>]"
    "                        [--no-notify-daemon] [--quiet] [<pack>]"
    "       onix-theme pick [--quiet]"
    "       onix-theme next [--source <tag>] [--no-notify-daemon] [--quiet]"
    "       onix-theme toggle-mode [--source <tag>] [--no-notify-daemon] [--quiet]"
    "       onix-theme toggle [--source <tag>] [--no-notify-daemon] [--quiet]"
    "       onix-theme density <compact|studio|zen> [--source <tag>] [--no-notify-daemon] [--quiet]"
    "       onix-theme shader <none|subtle-grain|crt-lottes> [--source <tag>] [--no-notify-daemon] [--quiet]"
    "       onix-theme status [--json]"
    "       onix-theme list [--json]"
    "       onix-theme seed [--quiet]"
  ]
  | str join "\n"
}

def die-usage [msg: string]: nothing -> nothing {
  print -e $"onix-theme: ($msg)"
  print -e (usage-text)
  exit 2
}

def die-err [msg: string]: nothing -> nothing {
  print -e $"onix-theme: ($msg)"
  exit 1
}

def env-or [name: string, fallback: string]: nothing -> string {
  let raw = ($env | get -o $name | default "")
  if ($raw | is-not-empty) { $raw } else { $fallback }
}

def env-paths []: nothing -> record {
  let home = (env-or "HOME" "")
  let config_home = (env-or "XDG_CONFIG_HOME" ($home | path join ".config"))
  let data_home = (env-or "XDG_DATA_HOME" ($home | path join ".local" "share"))
  let state_home = (env-or "XDG_STATE_HOME" ($home | path join ".local" "state"))
  let themes_user_dir = (env-or "ONIX_THEMES_DIR" ($data_home | path join "onix-themes"))
  let themes_store_dir = (env-or "ONIX_THEMES_STORE_DIR" "")
  let rio_shaders_store_dir = (env-or "ONIX_RIO_SHADERS_STORE_DIR" "")
  let state_file = (env-or "ONIX_THEME_STATE_FILE" ($state_home | path join "onix-theme" "state.json"))
  let current_dir = ($config_home | path join "onix-theme")
  let current_link = ($current_dir | path join "current")
  {
    config_home: $config_home
    data_home: $data_home
    state_home: $state_home
    themes_user_dir: $themes_user_dir
    themes_store_dir: $themes_store_dir
    rio_shaders_store_dir: $rio_shaders_store_dir
    state_file: $state_file
    current_dir: $current_dir
    current_link: $current_link
  }
}

def resolve-external-bin [name: string]: nothing -> string {
  if ($name | is-empty) {
    return ""
  }
  let found = (which -a $name | where type == "external")
  if ($found | is-not-empty) {
    $found | first | get path
  } else {
    ""
  }
}

def has-bin [name: string]: nothing -> bool {
  (resolve-external-bin $name) | is-not-empty
}

def path-occupied [p: string]: nothing -> bool {
  ($p | path exists) or ((try { $p | path type } catch { "" }) == "symlink")
}

def load-catalog [paths: record]: nothing -> record {
  let candidates = (
    [($paths.themes_user_dir | path join "catalog.json")]
    | append (
      if ($paths.themes_store_dir | is-not-empty) {
        [($paths.themes_store_dir | path join "catalog.json")]
      } else {
        []
      }
    )
  )

  for candidate in $candidates {
    if ($candidate | path exists) {
      let parsed = (try { open --raw $candidate | from json } catch { null })
      if ($parsed != null) and (($parsed | describe | str starts-with "record")) {
        let order = ($parsed | get -o packOrder | default [])
        let packs = ($parsed | get -o packs | default {})
        let def_pack = ($parsed | get -o defaultPack | default "op-xy")
        if ($order | is-not-empty) and (($packs | describe | str starts-with "record")) {
          return {
            pack_order: $order
            packs: $packs
            default_pack: $def_pack
          }
        }
      }
    }
  }

  {
    pack_order: $FALLBACK_PACK_ORDER
    packs: $FALLBACK_PACK_META
    default_pack: "op-xy"
  }
}

def resolve-pack-dir [paths: record, pack: string]: nothing -> string {
  let user_dir = ($paths.themes_user_dir | path join $pack)
  if ($user_dir | path exists) and ((try { $user_dir | path expand | path type } catch { "" }) == "dir") {
    return $user_dir
  }
  if ($paths.themes_store_dir | is-not-empty) {
    let store_dir = ($paths.themes_store_dir | path join $pack)
    if ($store_dir | path exists) and ((try { $store_dir | path expand | path type } catch { "" }) == "dir") {
      return $store_dir
    }
  }
  ""
}

def resolve-shader-file [paths: record, shader: string]: nothing -> string {
  let user_path = ($paths.config_home | path join "rio" "shaders" $"($shader).slangp")
  if ($user_path | path exists) {
    return $user_path
  }
  if ($paths.rio_shaders_store_dir | is-not-empty) {
    let store_path = ($paths.rio_shaders_store_dir | path join $"($shader).slangp")
    if ($store_path | path exists) {
      return $store_path
    }
  }
  $user_path
}

def is-valid-pack [catalog: record, val: string]: nothing -> bool {
  $val in $catalog.pack_order
}

def is-valid-mode [val: string]: nothing -> bool {
  $val in $MODES
}

def is-valid-density [val: string]: nothing -> bool {
  $val in $DENSITIES
}

def is-valid-shader [val: string]: nothing -> bool {
  $val in $SHADERS
}

def is-valid-source [val: string]: nothing -> bool {
  $val =~ '^[a-z0-9_][a-z0-9_-]{0,31}$'
}

def pack-info [paths: record, catalog: record, pack: string]: nothing -> record {
  let pack_dir = (resolve-pack-dir $paths $pack)
  let token_meta = if ($pack_dir | is-not-empty) {
    let tok_file = ($pack_dir | path join "tokens.json")
    if ($tok_file | path exists) {
      try { open --raw $tok_file | from json } catch { {} }
    } else {
      {}
    }
  } else {
    {}
  }

  let cat_meta = ($catalog.packs | get -o $pack | default {})
  let fb_meta = ($FALLBACK_PACK_META | get -o $pack | default {})

  let raw_mode = (
    $token_meta | get -o mode
    | default ($cat_meta | get -o mode)
    | default ($fb_meta | get -o mode)
    | default (if $pack in ["op-1-field", "e-ink-focus"] { "light" } else { "dark" })
  )
  let mode = if (is-valid-mode $raw_mode) { $raw_mode } else { "dark" }

  let raw_pair = (
    $token_meta | get -o pair
    | default ($cat_meta | get -o pair)
    | default ($fb_meta | get -o pair)
    | default (if $mode == "light" { "op-xy" } else { "op-1-field" })
  )
  let pair = if (is-valid-pack $catalog $raw_pair) {
    $raw_pair
  } else if $mode == "light" {
    "op-xy"
  } else {
    "op-1-field"
  }

  let label = (
    $token_meta | get -o label
    | default ($cat_meta | get -o label)
    | default ($fb_meta | get -o label)
    | default $pack
  )

  {
    id: $pack
    mode: $mode
    pair: $pair
    label: $label
  }
}

def default-state []: nothing -> record {
  {
    pack: "op-xy"
    mode: "dark"
    density: "studio"
    shader: "none"
    source: "default"
    updated_at: 0
  }
}

def read-state [paths: record, catalog: record]: nothing -> record {
  if not ($paths.state_file | path exists) {
    return (default-state)
  }
  let parsed = (try { open --raw $paths.state_file | from json } catch { null })
  if ($parsed == null) or (not ($parsed | describe | str starts-with "record")) {
    return (default-state)
  }

  let p = ($parsed | get -o pack)
  let m = ($parsed | get -o mode)
  let d = ($parsed | get -o density)
  let s = ($parsed | get -o shader)
  let src = ($parsed | get -o source | default "default")
  let raw_ts = ($parsed | get -o updated_at | default 0)

  if (
    (($p | describe) == "string")
    and (($m | describe) == "string")
    and (($d | describe) == "string")
    and (($s | describe) == "string")
    and (($src | describe) == "string")
    and (is-valid-pack $catalog $p)
    and (is-valid-mode $m)
    and (is-valid-density $d)
    and (is-valid-shader $s)
    and (is-valid-source $src)
  ) {
    let ts = (try { $raw_ts | into int } catch { 0 })
    return {
      pack: $p
      mode: $m
      density: $d
      shader: $s
      source: $src
      updated_at: $ts
    }
  }

  default-state
}

def atomic-write-file [target: string, mode: string, content: string]: nothing -> nothing {
  let dir = ($target | path dirname)
  let base = ($target | path basename)
  mkdir $dir
  let tmp = ($dir | path join $".($base).tmp.(random chars --length 10)")
  try {
    "" | save $tmp
    ^chmod $mode $tmp
    $content | save -f $tmp
    ^mv -f $tmp $target
  } catch {|err|
    try { rm -f $tmp }
    error make { msg: $"failed to write ($target): ($err.msg)" }
  }
}

def with-state-lock [paths: record, action: closure]: nothing -> nothing {
  let state_dir = ($paths.state_file | path dirname)
  mkdir $state_dir
  let lock_dir = ($state_dir | path join ".apply.lock")
  mut acquired = false
  for _ in 0..50 {
    let mk = (^mkdir $lock_dir | complete)
    if $mk.exit_code == 0 {
      $acquired = true
      break
    }
    sleep 100ms
  }
  if not $acquired {
    # Break stale lock if older than 10s so crashed callers cannot wedge theme switching.
    let stale = (try {
      let mtime = (ls -D $lock_dir | first | get modified)
      ((date now) - $mtime) > 10sec
    } catch { false })
    if $stale {
      try { rm -rf $lock_dir }
      let retry = (^mkdir $lock_dir | complete)
      if $retry.exit_code == 0 {
        $acquired = true
      }
    }
  }
  let has_lock = $acquired
  try {
    do $action
  } catch {|err|
    if $has_lock {
      try { rm -rf $lock_dir }
    }
    error make { msg: $err.msg }
  }
  if $has_lock {
    try { rm -rf $lock_dir }
  }
}

def atomic-copy-file [src: string, target: string, mode: string]: nothing -> nothing {
  let content = (open --raw $src)
  atomic-write-file $target $mode $content
}

def atomic-symlink [dest: string, link_path: string]: nothing -> nothing {
  let dir = ($link_path | path dirname)
  let base = ($link_path | path basename)
  mkdir $dir
  let tmp = ($dir | path join $".($base).link.(random chars --length 10)")
  try {
    ^ln -s $dest $tmp
    ^mv -Tf $tmp $link_path
  } catch {|err|
    try { rm -f $tmp }
    error make { msg: $"failed to symlink ($link_path) -> ($dest): ($err.msg)" }
  }
}

def current-uid []: nothing -> string {
  if ("/proc/self/status" | path exists) {
    let uid_lines = (
      open --raw "/proc/self/status"
      | lines
      | where {|line| $line | str starts-with "Uid:" }
    )
    if ($uid_lines | is-not-empty) {
      let parts = ($uid_lines | first | split row -r '\s+')
      let uid = ($parts | get -o 1 | default "")
      if ($uid =~ '^[0-9]+$') {
        return $uid
      }
    }
  }
  if (has-bin "id") {
    let res = (^id -u | complete)
    if $res.exit_code == 0 {
      return ($res.stdout | str trim)
    }
  }
  ""
}

def render-niri-theme-kdl [niri_src: string, density: string]: nothing -> string {
  let niri_gaps = match $density {
    "compact" => 4
    "studio" => 8
    "zen" => 16
    _ => 8
  }
  let rendered = (
    open --raw $niri_src
    | lines
    | each {|line|
      if ($line =~ '^\s*gaps\s+[0-9]+') {
        $line | str replace -r '^\s*gaps\s+[0-9]+' $"    gaps ($niri_gaps)"
      } else {
        $line
      }
    }
    | str join "\n"
  )
  $"($rendered)\n"
}

def update-niri [paths: record, pack_dir: string, density: string]: nothing -> nothing {
  let niri_src = ($pack_dir | path join "niri-theme.kdl")
  let niri_dst = ($paths.config_home | path join "niri" "onix-theme.kdl")
  if ($niri_src | path exists) {
    atomic-write-file $niri_dst "644" (render-niri-theme-kdl $niri_src $density)
  }

  if ((env-or "NIRI_SOCKET" "") | is-not-empty) and (has-bin "niri") {
    (^timeout 1 niri msg action load-config-file | complete) | ignore
  }
}

def update-noctalia [
  paths: record
  pack: string
  mode: string
  density: string
  pack_dir: string
]: nothing -> nothing {
  if ((env-or "WAYLAND_DISPLAY" "") | is-empty) or (not (has-bin "noctalia")) {
    return
  }
  let probe = (^timeout 0.5 noctalia msg theme-mode-get | complete)
  if $probe.exit_code != 0 {
    return
  }

  let user_wp = ($paths.data_home | path join "wallpapers" $"onix-($pack).png")
  let bundle_wp = ($pack_dir | path join "wallpaper.png")
  let wallpaper_path = if ($user_wp | path exists) {
    $user_wp
  } else if ($bundle_wp | path exists) {
    $bundle_wp
  } else {
    ""
  }

  (^timeout 1 noctalia msg color-scheme-set custom $pack | complete) | ignore
  (^timeout 1 noctalia msg theme-mode-set $mode | complete) | ignore
  if ($wallpaper_path | is-not-empty) {
    (^timeout 1 noctalia msg wallpaper-set $wallpaper_path | complete) | ignore
  }
  (^timeout 1 noctalia msg templates-apply | complete) | ignore

  if $density == "zen" {
    (^timeout 1 noctalia msg bar-hide | complete) | ignore
  } else {
    (^timeout 1 noctalia msg bar-show | complete) | ignore
  }

  (^timeout 1 noctalia msg plugin "brittonr/rex-fleet:bar" all refresh | complete) | ignore
}

def extract-rio-colors [theme_file: string]: nothing -> list<string> {
  if ($theme_file | is-empty) or (not ($theme_file | path exists)) {
    return []
  }
  mut in_colors = false
  mut colors = []
  for line in (open --raw $theme_file | lines) {
    if ($line =~ '^\[colors\]\s*$') {
      $in_colors = true
      continue
    }
    if $in_colors and ($line | str starts-with "[") {
      break
    }
    if $in_colors {
      $colors = ($colors | append $line)
    }
  }
  $colors
}

def update-rio [paths: record, pack_dir: string, density: string, shader: string]: nothing -> nothing {
  let rio_theme_src = ($pack_dir | path join "rio-theme.toml")
  let rio_current_theme = ($paths.config_home | path join "rio" "themes" "current.toml")
  if ($rio_theme_src | path exists) {
    atomic-copy-file $rio_theme_src $rio_current_theme "644"
  }

  let rio_cfg = ($paths.config_home | path join "rio" "config.toml")
  if not ($rio_cfg | path exists) {
    return
  }

  let rio_dims = match $density {
    "compact" => { font_size: 11, margin: 8 }
    "studio" => { font_size: 12, margin: 14 }
    "zen" => { font_size: 13, margin: 24 }
    _ => { font_size: 12, margin: 14 }
  }
  let rio_font_size = $rio_dims.font_size
  let rio_margin = $rio_dims.margin

  let rio_backend = if $shader == "none" { "Vulkan" } else { "Webgpu" }
  let shader_path = if $shader == "none" { "" } else { resolve-shader-file $paths $shader }
  let theme_colors = (extract-rio-colors $rio_theme_src)

  mut section = ""
  mut in_filters = false
  mut skip_colors = false
  mut saw_colors = false
  mut out_lines = []

  for line in (open --raw $rio_cfg | lines) {
    if ($line | str starts-with "[") {
      $skip_colors = false
      $in_filters = false
      $section = ($line | str trim --right)
      if $section == "[colors]" {
        $saw_colors = true
        $out_lines = ($out_lines | append "[colors]" | append $theme_colors)
        $skip_colors = true
        continue
      }
      $out_lines = ($out_lines | append $line)
      continue
    }
    if $skip_colors {
      continue
    }
    if $section == "" and ($line =~ '^\s*margin\s*=') {
      $out_lines = ($out_lines | append $"margin = [($rio_margin)]")
      continue
    }
    if $section == "[fonts]" and ($line =~ '^\s*size\s*=') {
      $out_lines = ($out_lines | append $"size = ($rio_font_size)")
      continue
    }
    if $section == "[renderer]" and $in_filters {
      if ($line | str contains "]") {
        $in_filters = false
      }
      continue
    }
    if $section == "[renderer]" and ($line =~ '^\s*filters\s*=') {
      if not ($line | str contains "]") {
        $in_filters = true
      }
      continue
    }
    if $section == "[renderer]" and ($line =~ '^\s*backend\s*=') {
      $out_lines = ($out_lines | append $"backend = \"($rio_backend)\"")
      if ($shader_path | is-not-empty) {
        $out_lines = ($out_lines | append $"filters = [\"($shader_path)\"]")
      }
      continue
    }
    $out_lines = ($out_lines | append $line)
  }

  if (not $saw_colors) and ($theme_colors | is-not-empty) {
    $out_lines = ($out_lines | append "" | append "[colors]" | append $theme_colors)
  }

  let rendered = (($out_lines | str join "\n") + "\n")
  atomic-write-file $rio_cfg "644" $rendered
}

def update-helix [paths: record, pack_dir: string]: nothing -> nothing {
  let helix_src = ($pack_dir | path join "helix.toml")
  let helix_dst = ($paths.config_home | path join "helix" "themes" "onix-current.toml")
  if ($helix_src | path exists) {
    atomic-copy-file $helix_src $helix_dst "644"
  }

  let should_signal = (
    ((env-or "WAYLAND_DISPLAY" "") | is-not-empty)
    or ((env-or "DISPLAY" "") | is-not-empty)
    or ((env-or "ONIX_THEME_SIGNAL_HELIX" "0") == "1")
  )
  if not $should_signal {
    return
  }

  let uid = (current-uid)
  if ($uid | is-empty) {
    return
  }
  if (has-bin "pkill") {
    (^pkill -USR1 -u $uid -x hx | complete) | ignore
    (^pkill -USR1 -u $uid -x .hx-wrapped | complete) | ignore
  }
}

def update-cli-consumers [paths: record]: nothing -> nothing {
  atomic-symlink ($paths.current_link | path join "fuzzel.ini") ($paths.config_home | path join "fuzzel" "fuzzel.ini")
  atomic-symlink ($paths.current_link | path join "btop.theme") ($paths.config_home | path join "btop" "themes" "onix-current.theme")
}

def update-gtk-dconf [mode: string]: nothing -> nothing {
  if ((env-or "DBUS_SESSION_BUS_ADDRESS" "") | is-empty) {
    return
  }
  let scheme = if $mode == "light" { "prefer-light" } else { "prefer-dark" }
  if (has-bin "gsettings") {
    (^timeout 1 gsettings set org.gnome.desktop.interface color-scheme $scheme | complete) | ignore
  }
  if (has-bin "dconf") {
    (^timeout 1 dconf write /org/gnome/desktop/interface/color-scheme $"'($scheme)'" | complete) | ignore
  }
}

def notify-daemon [pack: string, mode: string, density: string, shader: string]: nothing -> nothing {
  let raw_port = (env-or "REX_NIRI_PORT_MESH_PORT" "18080")
  let port = (try { $raw_port | into int } catch { -1 })
  if $port < 1 or $port > 65535 {
    return
  }
  if not (has-bin "curl") {
    return
  }

  let payload = (
    {
      pack: $pack
      mode: $mode
      density: $density
      shader: $shader
      source: "desktop"
    }
    | to json --raw
  )

  (
    ^curl -sf --max-time 1
      -X POST $"http://127.0.0.1:($port)/api/action/theme"
      -H "Content-Type: application/json"
      -H "X-Rex-Cockpit: 1"
      -H $"Origin: http://127.0.0.1:($port)"
      --data-binary $payload
    | complete
  )
  | ignore
}

def do-apply [
  req_pack: string
  req_mode: string
  req_density: string
  req_shader: string
  req_source: string
  notify: bool
  quiet: bool
]: nothing -> nothing {
  let paths = (env-paths)
  let catalog = (load-catalog $paths)

  # Validate explicit caller arguments before acquiring the state lock so
  # `die-usage` (exit 2) never leaks `.apply.lock`.
  if ($req_pack | is-not-empty) and (not (is-valid-pack $catalog $req_pack)) {
    let allowed = ($catalog.pack_order | str join " ")
    die-usage $"invalid pack '($req_pack)' \(allowed: ($allowed)\)"
  }
  if ($req_mode | is-not-empty) and (not (is-valid-mode $req_mode)) {
    die-usage $"invalid mode '($req_mode)' \(allowed: dark, light\)"
  }
  if ($req_density | is-not-empty) and (not (is-valid-density $req_density)) {
    die-usage $"invalid density '($req_density)' \(allowed: compact, studio, zen\)"
  }
  if ($req_shader | is-not-empty) and (not (is-valid-shader $req_shader)) {
    die-usage $"invalid shader '($req_shader)' \(allowed: none, subtle-grain, crt-lottes\)"
  }
  if not (is-valid-source $req_source) {
    die-usage $"invalid source '($req_source)' \(allowed: [a-z0-9_-], 1..32 chars, no leading '-'\)"
  }

  with-state-lock $paths {
    do-apply-unlocked $paths $catalog $req_pack $req_mode $req_density $req_shader $req_source $notify $quiet
  }
}

def do-apply-unlocked [
  paths: record
  catalog: record
  req_pack: string
  req_mode: string
  req_density: string
  req_shader: string
  req_source: string
  notify: bool
  quiet: bool
]: nothing -> nothing {
  let cur = (read-state $paths $catalog)

  let pack = if ($req_pack | is-not-empty) { $req_pack } else { $cur.pack }
  if not (is-valid-pack $catalog $pack) {
    let allowed = ($catalog.pack_order | str join " ")
    die-usage $"invalid pack '($pack)' \(allowed: ($allowed)\)"
  }

  let mode = if ($req_mode | is-not-empty) {
    $req_mode
  } else if ($req_pack | is-not-empty) {
    (pack-info $paths $catalog $pack).mode
  } else {
    $cur.mode
  }
  if not (is-valid-mode $mode) {
    die-usage $"invalid mode '($mode)' \(allowed: dark, light\)"
  }

  let density = if ($req_density | is-not-empty) { $req_density } else { $cur.density }
  if not (is-valid-density $density) {
    die-usage $"invalid density '($density)' \(allowed: compact, studio, zen\)"
  }

  let shader = if ($req_shader | is-not-empty) { $req_shader } else { $cur.shader }
  if not (is-valid-shader $shader) {
    die-usage $"invalid shader '($shader)' \(allowed: none, subtle-grain, crt-lottes\)"
  }

  if not (is-valid-source $req_source) {
    die-usage $"invalid source '($req_source)' \(allowed: [a-z0-9_-], 1..32 chars, no leading '-'\)"
  }

  let pack_dir = (resolve-pack-dir $paths $pack)
  if ($pack_dir | is-empty) {
    error make { msg: $"theme pack '($pack)' not found in '($paths.themes_user_dir)'" }
  }

  let now_ts = ((date now | into int) // 1_000_000_000)
  let updated_at = if $now_ts <= $cur.updated_at {
    $cur.updated_at + 1
  } else {
    $now_ts
  }

  let next_state = {
    pack: $pack
    mode: $mode
    density: $density
    shader: $shader
    source: $req_source
    updated_at: $updated_at
  }
  let next_json = (($next_state | to json --indent 2) + "\n")

  # 1. Persist canonical state atomically (0600, matching rex-niri theme_sync.rs).
  atomic-write-file $paths.state_file "600" $next_json

  # 2. Atomically swap ~/.config/onix-theme/current symlink -> pack bundle.
  atomic-symlink $pack_dir $paths.current_link

  # 3. Propagate to live desktop consumers (best-effort, non-fatal when headless).
  update-niri $paths $pack_dir $density
  update-rio $paths $pack_dir $density $shader
  update-helix $paths $pack_dir
  update-cli-consumers $paths
  update-gtk-dconf $mode
  update-noctalia $paths $pack $mode $density $pack_dir

  # 4. Notify rex-niri Port Mesh daemon for live Desktop <-> Pixel sync.
  if $notify {
    notify-daemon $pack $mode $density $shader
  }

  if not $quiet {
    print $"applied pack=($pack) mode=($mode) density=($density) shader=($shader) source=($req_source)"
  }
}

# Onix live theme, density, and shader switcher
def main [] {
  print (usage-text)
}

# Apply a theme pack, color mode, density, or Rio shader live without rebuild
def "main apply" [
  pack_arg?: string             # Optional positional theme pack ID
  --pack: string                # Theme pack ID to apply
  --mode: string                # Color mode (dark | light)
  --density: string             # UI density (compact | studio | zen)
  --shader: string              # Rio WebGPU shader (none | subtle-grain | crt-lottes)
  --source: string = "desktop"  # Origin tag recorded in state.json
  --no-notify-daemon            # Skip notifying rex-niri Port Mesh daemon
  --quiet (-q)                  # Suppress stdout summary line
] {
  let req_pack = if ($pack | is-not-empty) and ($pack_arg | is-not-empty) {
    die-usage $"unexpected extra argument: ($pack_arg)"
    ""
  } else if ($pack | is-not-empty) {
    $pack
  } else if ($pack_arg | is-not-empty) {
    $pack_arg
  } else {
    ""
  }

  do-apply $req_pack ($mode | default "") ($density | default "") ($shader | default "") $source (not $no_notify_daemon) $quiet
}

# Cycle to the next theme pack in catalog order
def "main next" [
  --source: string = "desktop"  # Origin tag recorded in state.json
  --no-notify-daemon            # Skip notifying rex-niri Port Mesh daemon
  --quiet (-q)                  # Suppress stdout summary line
] {
  let paths = (env-paths)
  let catalog = (load-catalog $paths)
  let cur = (read-state $paths $catalog)
  let order = $catalog.pack_order
  let count = ($order | length)

  mut next_idx = 0
  for row in ($order | enumerate) {
    if $row.item == $cur.pack {
      $next_idx = (($row.index + 1) mod $count)
      break
    }
  }
  let next_pack = ($order | get $next_idx)
  do-apply $next_pack "" "" "" $source (not $no_notify_daemon) $quiet
}

# Toggle between the active pack and its opposite-mode pair
def "main toggle-mode" [
  --source: string = "desktop"  # Origin tag recorded in state.json
  --no-notify-daemon            # Skip notifying rex-niri Port Mesh daemon
  --quiet (-q)                  # Suppress stdout summary line
] {
  let paths = (env-paths)
  let catalog = (load-catalog $paths)
  let cur = (read-state $paths $catalog)
  let info = (pack-info $paths $catalog $cur.pack)
  do-apply $info.pair "" "" "" $source (not $no_notify_daemon) $quiet
}

# Alias for `toggle-mode`
def "main toggle" [
  --source: string = "desktop"  # Origin tag recorded in state.json
  --no-notify-daemon            # Skip notifying rex-niri Port Mesh daemon
  --quiet (-q)                  # Suppress stdout summary line
] {
  main toggle-mode --source $source --no-notify-daemon=$no_notify_daemon --quiet=$quiet
}

# Switch UI density preset (compact | studio | zen)
def "main density" [
  density: string               # Density preset: compact, studio, or zen
  --source: string = "desktop"  # Origin tag recorded in state.json
  --no-notify-daemon            # Skip notifying rex-niri Port Mesh daemon
  --quiet (-q)                  # Suppress stdout summary line
] {
  if not (is-valid-density $density) {
    die-usage $"invalid density '($density)' \(allowed: compact, studio, zen\)"
  }
  do-apply "" "" $density "" $source (not $no_notify_daemon) $quiet
}

# Switch Rio GPU shader preset (none | subtle-grain | crt-lottes)
def "main shader" [
  shader: string                # Shader preset: none, subtle-grain, or crt-lottes
  --source: string = "desktop"  # Origin tag recorded in state.json
  --no-notify-daemon            # Skip notifying rex-niri Port Mesh daemon
  --quiet (-q)                  # Suppress stdout summary line
] {
  if not (is-valid-shader $shader) {
    die-usage $"invalid shader '($shader)' \(allowed: none, subtle-grain, crt-lottes\)"
  }
  do-apply "" "" "" $shader $source (not $no_notify_daemon) $quiet
}

# Print current theme state (text or canonical JSON with available_packs)
def "main status" [
  --json (-j)  # Emit compact JSON matching rex-niri /api/theme schema
] {
  let paths = (env-paths)
  let catalog = (load-catalog $paths)
  let cur = (read-state $paths $catalog)

  if $json {
    let payload = ($cur | insert available_packs $catalog.pack_order)
    print ($payload | to json --raw)
  } else {
    print $"pack=($cur.pack) mode=($cur.mode) density=($cur.density) shader=($cur.shader) source=($cur.source)"
  }
}

# List all available theme packs (text or structured JSON array)
def "main list" [
  --json (-j)  # Emit JSON array of {id, label, mode, pair, active}
] {
  let paths = (env-paths)
  let catalog = (load-catalog $paths)
  let cur = (read-state $paths $catalog)

  let entries = (
    $catalog.pack_order
    | each {|p|
      let info = (pack-info $paths $catalog $p)
      {
        id: $info.id
        label: $info.label
        mode: $info.mode
        pair: $info.pair
        active: ($p == $cur.pack)
      }
    }
  )

  if $json {
    print ($entries | to json)
  } else {
    for e in $entries {
      let marker = if $e.active { "*" } else { " " }
      let id_col = ($e.id | fill --alignment left --character " " --width 16)
      let mode_col = ($e.mode | fill --alignment left --character " " --width 5)
      let label_col = ($e.label | fill --alignment left --character " " --width 16)
      print $"($marker) ($id_col) [($mode_col)]  ($label_col)  \(pair: ($e.pair)\)"
    }
  }
}

# Idempotently seed missing XDG theme files and symlinks for the active pack
def "main seed" [
  --quiet (-q)  # Suppress stdout summary line
] {
  let paths = (env-paths)
  let catalog = (load-catalog $paths)
  let cur = (read-state $paths $catalog)
  let pack = $cur.pack
  let pack_dir = (resolve-pack-dir $paths $pack)
  if ($pack_dir | is-empty) {
    error make { msg: $"theme pack '($pack)' not found in '($paths.themes_user_dir)'" }
  }

  mkdir $paths.current_dir
  mkdir ($paths.config_home | path join "niri")
  mkdir ($paths.config_home | path join "fuzzel")
  mkdir ($paths.config_home | path join "helix" "themes")
  mkdir ($paths.config_home | path join "rio" "themes")
  mkdir ($paths.config_home | path join "btop" "themes")

  if not (path-occupied $paths.current_link) {
    atomic-symlink $pack_dir $paths.current_link
  }

  let niri_dst = ($paths.config_home | path join "niri" "onix-theme.kdl")
  let niri_src = ($pack_dir | path join "niri-theme.kdl")
  if (not ($niri_dst | path exists)) and ($niri_src | path exists) {
    atomic-write-file $niri_dst "644" (render-niri-theme-kdl $niri_src $cur.density)
  }

  let fuzzel_dst = ($paths.config_home | path join "fuzzel" "fuzzel.ini")
  if not (path-occupied $fuzzel_dst) {
    atomic-symlink ($paths.current_link | path join "fuzzel.ini") $fuzzel_dst
  }

  let helix_dst = ($paths.config_home | path join "helix" "themes" "onix-current.toml")
  let helix_src = ($pack_dir | path join "helix.toml")
  if (not ($helix_dst | path exists)) and ($helix_src | path exists) {
    atomic-copy-file $helix_src $helix_dst "644"
  }

  let rio_dst = ($paths.config_home | path join "rio" "themes" "current.toml")
  let rio_src = ($pack_dir | path join "rio-theme.toml")
  if (not ($rio_dst | path exists)) and ($rio_src | path exists) {
    atomic-copy-file $rio_src $rio_dst "644"
  }

  let btop_dst = ($paths.config_home | path join "btop" "themes" "onix-current.theme")
  if not (path-occupied $btop_dst) {
    atomic-symlink ($paths.current_link | path join "btop.theme") $btop_dst
  }

  if not $quiet {
    print $"seeded pack=($pack)"
  }
}

# Interactive fuzzel picker for theme packs, densities, and Rio shaders
def "main pick" [
  --quiet (-q)  # Suppress stdout summary line after applying selection
] {
  if not (has-bin "fuzzel") {
    die-err "fuzzel is required for interactive pick"
  }

  let paths = (env-paths)
  let catalog = (load-catalog $paths)
  let cur = (read-state $paths $catalog)

  mut items = []
  for p in $catalog.pack_order {
    let info = (pack-info $paths $catalog $p)
    let mark = if $p == $cur.pack { "*" } else { " " }
    $items = ($items | append {
      kind: "pack"
      value: $p
      display: $"($mark) [($info.mode)] ($info.label) \(($p)\)"
    })
  }
  for d in $DENSITIES {
    let mark = if $d == $cur.density { "*" } else { " " }
    $items = ($items | append {
      kind: "density"
      value: $d
      display: $"($mark) [density] ($d)"
    })
  }
  for s in $SHADERS {
    let mark = if $s == $cur.shader { "*" } else { " " }
    $items = ($items | append {
      kind: "shader"
      value: $s
      display: $"($mark) [shader] ($s)"
    })
  }

  let rows = (
    $items
    | enumerate
    | each {|row| $"($row.index + 1)\t($row.item.display)" }
    | str join "\n"
  )

  let line_count = ([($items | length), 18] | math min)
  let res = (
    $rows
    | ^fuzzel --dmenu --only-match --prompt "theme › " --with-nth=2 --match-nth=2 --accept-nth=1 --width 54 --lines $line_count
    | complete
  )
  if $res.exit_code != 0 {
    return
  }

  let selected = ($res.stdout | str trim)
  if ($selected | is-empty) {
    return
  }

  let pos = (try { ($selected | into int) - 1 } catch { -1 })
  if $pos < 0 or $pos >= ($items | length) {
    return
  }
  let picked = ($items | get -o $pos)
  if ($picked | is-empty) {
    return
  }

  match $picked.kind {
    "pack" => { do-apply $picked.value "" "" "" "desktop" true $quiet }
    "density" => { do-apply "" "" $picked.value "" "desktop" true $quiet }
    "shader" => { do-apply "" "" "" $picked.value "desktop" true $quiet }
    _ => { }
  }
}
