#!/usr/bin/env nu
# onix-menu: Unified Mantle-ready OnixOS Command Palette.
#
# Pure Nushell (zero bash, zero Python, zero POSIX coreutils). Reads its
# declarative menu tree from the compiled `onix-cockpit.ncl` JSON manifest via
# `$env.ONIX_COCKPIT_MANIFEST` (with fallback to XDG/system JSON or in-process
# `mantle eval` / `nickel export` of sibling `onix-cockpit.ncl`).
#
# Usage:
#   onix-menu                      Interactive hierarchical fuzzel palette
#   onix-menu --flat               Interactive flat fuzzy search across all actions
#   onix-menu list [--json] [--all] [--live] [--category <id>] [--host <name>]
#   onix-menu category <id>        Jump directly into one category menu
#   onix-menu run <action-id> [--inline] [--force]

const SELF_SCRIPT = (path self)
const SELF_DIR = (path self | path dirname)

const TERMINAL_BUILTINS = [
  "amd-npu-status",
  "c0sd-status",
  "cairn-changes",
  "cloud-hypervisor-status",
  "egpu-status",
  "failed-units",
  "kiln-machines",
  "swarm-news-feed",
  "system-generation",
]

# --- Manifest loading & host capability filtering ---

def load-manifest [] {
  let env_path = ($env.ONIX_COCKPIT_MANIFEST? | default "" | str trim)
  if ($env_path | is-not-empty) {
    if not ($env_path | path exists) {
      error make { msg: $"ONIX_COCKPIT_MANIFEST file not found: ($env_path)" }
    }
    return (open --raw $env_path | from json)
  }

  let xdg_cfg = ($env.XDG_CONFIG_HOME? | default ($env.HOME | path join ".config"))
  let json_fallbacks = [
    ($xdg_cfg | path join "onix" "cockpit-manifest.json")
    "/etc/onix/cockpit-manifest.json"
    ($xdg_cfg | path join "onix" "cockpit.json")
    "/etc/onix/cockpit.json"
  ]
  for candidate in $json_fallbacks {
    if ($candidate | path exists) {
      return (open --raw $candidate | from json)
    }
  }

  let ncl_path = ($SELF_DIR | path join "onix-cockpit.ncl" | path expand)
  if ($ncl_path | path exists) {
    if (which mantle | is-not-empty) {
      let res = (^mantle eval $ncl_path | complete)
      if $res.exit_code == 0 {
        return ($res.stdout | from json)
      }
    }
    if (which nickel | is-not-empty) {
      let res = (^nickel export --format json $ncl_path | complete)
      if $res.exit_code == 0 {
        return ($res.stdout | from json)
      }
    }
    if (which ncl | is-not-empty) {
      let res = (^ncl export --format json $ncl_path | complete)
      if $res.exit_code == 0 {
        return ($res.stdout | from json)
      }
    }
  }

  error make {
    msg: "Could not locate cockpit manifest. Set ONIX_COCKPIT_MANIFEST or install mantle/nickel."
  }
}

def resolve-hostname [override?: string]: nothing -> string {
  if ($override | is-not-empty) {
    return ($override | str trim)
  }
  let env_host = ($env.ONIX_MENU_HOST? | default "" | str trim)
  if ($env_host | is-not-empty) {
    return $env_host
  }
  (sys host | get -o hostname | default "unknown" | str trim)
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

def action-available [action: record, host: string]: nothing -> bool {
  let req_hosts = ($action.requires_host? | default [])
  if ($req_hosts | is-not-empty) and not ($host in $req_hosts) {
    return false
  }

  let req_bins = ($action.requires_bin? | default [])
  for bin in $req_bins {
    if not (has-bin $bin) {
      return false
    }
  }

  let req_any_bins = ($action.requires_any_bin? | default [])
  if ($req_any_bins | is-not-empty) {
    if not ($req_any_bins | any {|bin| has-bin $bin }) {
      return false
    }
  }

  let req_paths = ($action.requires_path? | default [])
  for p in $req_paths {
    if not ($p | path exists) {
      return false
    }
  }

  let req_any_paths = ($action.requires_any_path? | default [])
  if ($req_any_paths | is-not-empty) {
    if not ($req_any_paths | any {|p| $p | path exists }) {
      return false
    }
  }

  let req_any_probes = ($action.requires_any_probe? | default [])
  if ($req_any_probes | is-not-empty) {
    let matched = ($req_any_probes | any {|probe|
      if ($probe | str starts-with "/") {
        $probe | path exists
      } else {
        has-bin $probe
      }
    })
    if not $matched {
      return false
    }
  }

  true
}

def filter-manifest [manifest: record, host: string, include_all: bool]: nothing -> list<record> {
  mut categories = []
  for cat in $manifest.categories {
    let actions = (
      $cat.actions
      | each {|act|
          let ok = (action-available $act $host)
          $act | merge {
            category: $cat.id
            category_label: $cat.label
            available: $ok
          }
        }
      | where {|act| $include_all or $act.available }
    )
    if ($actions | is-not-empty) {
      $categories = ($categories | append ($cat | merge {
        action_count: ($actions | length)
        actions: $actions
      }))
    }
  }
  $categories
}

def flatten-actions [categories: list<record>]: nothing -> list<record> {
  mut out = []
  for cat in $categories {
    for act in $cat.actions {
      $out = ($out | append $act)
    }
  }
  $out
}

# --- Bounded command helper & live hardware status badges ---

def run-bounded [timeout_secs: string, argv: list<string>]: nothing -> record {
  if ($argv | is-empty) {
    return { stdout: "", stderr: "", exit_code: 1 }
  }
  let cmd = ($argv | first)
  let args = ($argv | skip 1)
  try {
    if (has-bin "timeout") {
      ^timeout --kill-after=0.2 $timeout_secs $cmd ...$args | complete
    } else {
      ^$cmd ...$args | complete
    }
  } catch {|err|
    { stdout: "", stderr: $err.msg, exit_code: 1 }
  }
}

def probe-power-profile []: nothing -> string {
  if not (has-bin "powerprofilesctl") {
    return ""
  }
  let res = (run-bounded "0.8" ["powerprofilesctl", "get"])
  if $res.exit_code == 0 {
    $res.stdout | str trim | lines | get -o 0 | default "" | str trim
  } else {
    ""
  }
}

def probe-tablet-osk []: nothing -> string {
  let state_file = ($env.ONIX_TABLET_MODE_STATE? | default "/run/aspen3-tablet-mode/state" | str trim)
  let tablet_state = if ($state_file | path exists) {
    try { open --raw $state_file | str trim | str lowercase } catch { "" }
  } else {
    ""
  }
  let wvkbd_running = if (has-bin "pgrep") {
    let pg = (run-bounded "0.5" ["pgrep", "-x", "wvkbd-mobintl"])
    $pg.exit_code == 0
  } else {
    false
  }
  if ($tablet_state in ["tablet", "laptop"]) {
    if $wvkbd_running { $"($tablet_state)/osk-ready" } else { $tablet_state }
  } else if $wvkbd_running {
    "ready"
  } else {
    "off"
  }
}

def probe-egpu-status []: nothing -> string {
  let pci_dir = ($env.ONIX_PCI_DEVICES_DIR? | default "/sys/bus/pci/devices" | str trim)
  if not ($pci_dir | path exists) {
    return "detached"
  }
  let entries = (try { ls $pci_dir } catch { [] })
  for dev in $entries {
    let vendor_file = ($dev.name | path join "vendor")
    if ($vendor_file | path exists) {
      let vendor = (try { open --raw $vendor_file | str trim | str lowercase } catch { "" })
      if $vendor == "0x10de" {
        return "attached"
      }
    }
  }
  "detached"
}

def probe-amd-npu []: nothing -> string {
  let dev_node = ($env.ONIX_NPU_DEV? | default "/dev/accel/accel0" | str trim)
  let mod_dir = ($env.ONIX_NPU_MODULE_DIR? | default "/sys/module/amdxdna" | str trim)
  if ($dev_node | path exists) {
    return "ready"
  }
  if ($mod_dir | path exists) {
    let initstate = ($mod_dir | path join "initstate")
    if ($initstate | path exists) {
      let state = (try { open --raw $initstate | str trim } catch { "" })
      if $state == "live" {
        return "ready"
      }
    } else {
      return "ready"
    }
  }
  "absent"
}

def probe-flow-shield []: nothing -> string {
  let state_home = ($env.XDG_STATE_HOME? | default ($env.HOME | path join ".local" "state"))
  let state_file = ($env.ONIX_FLOW_STATE? | default ($state_home | path join "onix-flow" "state.json") | str trim)
  if not ($state_file | path exists) {
    return ""
  }
  let parsed = (try { open --raw $state_file | from json } catch { null })
  if $parsed == null {
    return ""
  }
  let is_active = ($parsed.active? | default false)
  if not $is_active {
    return "shield:off"
  }
  let until_raw = ($parsed.until? | default "")
  if ($until_raw | is-not-empty) {
    let not_expired = (try { ($until_raw | into datetime) > (date now) } catch { true })
    if not $not_expired {
      return "shield:off"
    }
  }
  "shield:on"
}

def hardware-live-badges [visible_ids?: list<string>]: nothing -> record {
  let check_all = ($visible_ids == null)
  let ids = ($visible_ids | default [])
  mut badges = {}

  if $check_all or ("hw-power-profile" in $ids) {
    $badges = ($badges | upsert hw-power-profile (probe-power-profile))
  }
  if $check_all or ("hw-tablet-osk" in $ids) {
    $badges = ($badges | upsert hw-tablet-osk (probe-tablet-osk))
  }
  if $check_all or ("hw-egpu-status" in $ids) {
    $badges = ($badges | upsert hw-egpu-status (probe-egpu-status))
  }
  if $check_all or ("hw-amd-npu" in $ids) {
    $badges = ($badges | upsert hw-amd-npu (probe-amd-npu))
  }
  if $check_all or ("fleet-onix-flow" in $ids) or ("fleet-flow-toggle" in $ids) {
    let flow = (probe-flow-shield)
    $badges = ($badges | upsert fleet-onix-flow $flow | upsert fleet-flow-toggle $flow)
  }
  $badges
}

def apply-live-badges [categories: list<record>, badges: record]: nothing -> list<record> {
  $categories
  | each {|cat|
      let annotated = (
        $cat.actions
        | each {|act|
            let badge = ($badges | get -o $act.id | default "")
            if ($badge | is-not-empty) {
              $act | merge {
                label: $"($act.label) [($badge)]"
                live_badge: $badge
              }
            } else {
              $act
            }
          }
      )
      $cat | merge { actions: $annotated }
    }
}

# --- UI, notifications, and process spawning ---

def notify [title: string, body: string, urgency: string = "low"]: nothing -> nothing {
  if (has-bin "notify-send") {
    ^notify-send -a "Onix Cockpit" -u $urgency $title $body
  } else {
    print -e $"[($title)] ($body)"
  }
}

def pad-right [text: string, width: int]: nothing -> string {
  $text | fill --alignment left --character " " --width $width
}

def fuzzel-pick-searchable [rows: list<record>, prompt: string, width: int = 86, lines: int = 16] {
  if ($rows | is-empty) {
    return null
  }
  if not (has-bin "fuzzel") {
    error make { msg: "fuzzel is not installed in PATH" }
  }

  let numbered = (
    $rows
    | enumerate
    | each {|row|
        let disp = ($row.item.display | str replace -a "\t" " ")
        let srch = ($row.item.search | str replace -a "\t" " ")
        $"($row.index + 1)\t($disp)\t($srch)"
      }
    | str join "\n"
  )

  let res = (
    $numbered
    | ^fuzzel --dmenu --only-match --prompt $prompt --with-nth=2 --match-nth=3 --accept-nth=1 --width $width --lines $lines --minimal-lines
    | complete
  )

  if $res.exit_code != 0 {
    return null
  }
  let raw_idx = ($res.stdout | str trim)
  if ($raw_idx | is-empty) {
    return null
  }
  let idx = (try { ($raw_idx | into int) - 1 } catch { -1 })
  if $idx < 0 or $idx >= ($rows | length) {
    return null
  }
  $idx
}

def fuzzel-pick [items: list<string>, prompt: string, width: int = 86, lines: int = 16] {
  let rows = ($items | each {|it| { display: $it, search: $it } })
  fuzzel-pick-searchable $rows $prompt $width $lines
}

def fuzzel-prompt-text [prompt: string, placeholder: string = "", width: int = 72] {
  if not (has-bin "fuzzel") {
    error make { msg: "fuzzel is not installed in PATH" }
  }

  let res = if ($placeholder | is-not-empty) {
    ^fuzzel --dmenu --prompt-only $prompt --placeholder $placeholder --width $width | complete
  } else {
    ^fuzzel --dmenu --prompt-only $prompt --width $width | complete
  }

  if $res.exit_code != 0 {
    return null
  }
  let text = ($res.stdout | str trim)
  if ($text | is-empty) { null } else { $text }
}

def fuzzel-confirm [label: string]: nothing -> bool {
  let picked = (fuzzel-pick ["No — cancel", $"Yes — ($label)"] $"confirm › " 60 2)
  $picked == 1
}

def self-argv []: nothing -> list<string> {
  let env_self = ($env.ONIX_MENU_SELF? | default "" | str trim)
  if ($env_self | is-not-empty) and ($env_self | path exists) {
    return [$env_self]
  }
  if (($SELF_SCRIPT | path basename) == ".onix-menu-wrapped") {
    let sibling = ($SELF_DIR | path join "onix-menu")
    if ($sibling | path exists) {
      return [$sibling]
    }
  }
  let resolved = (resolve-external-bin "onix-menu")
  if ($resolved | is-not-empty) {
    return [$resolved]
  }
  ["nu", $SELF_SCRIPT]
}

def resolve-argv-executable [argv: list<string>]: nothing -> list<string> {
  if ($argv | is-empty) {
    return $argv
  }
  let cmd = ($argv | first)
  let rest = ($argv | skip 1)
  if $cmd == "onix-menu" {
    return ((self-argv) | append $rest)
  }
  if ($cmd | str contains "/") {
    return $argv
  }
  let resolved = (resolve-external-bin $cmd)
  if ($resolved | is-not-empty) {
    return ([$resolved] | append $rest)
  }
  $argv
}

def parse-command-tokens [raw: string]: nothing -> list<string> {
  let trimmed = ($raw | str trim)
  if ($trimmed | is-empty) {
    return []
  }
  $trimmed
  | split row -r '\s+'
  | where {|tok| $tok | is-not-empty }
}

def resolve-terminal-argv [] {
  let candidates = [
    ($env.ONIX_MENU_TERMINAL? | default "" | str trim)
    ($env.ONIX_JUMP_TERMINAL? | default "" | str trim)
    "rio"
    "wezterm"
    "kitty"
    "ghostty"
    "foot"
    "alacritty"
  ]

  for cand in $candidates {
    let toks = (parse-command-tokens $cand)
    if ($toks | is-empty) {
      continue
    }
    let resolved = (resolve-external-bin ($toks | first))
    if ($resolved | is-not-empty) {
      return ([$resolved] | append ($toks | skip 1))
    }
  }

  error make { msg: "No terminal found. Set ONIX_MENU_TERMINAL or install rio/wezterm/kitty/ghostty/foot/alacritty." }
}

def terminal-wrap-argv [inner_argv: list<string>]: nothing -> list<string> {
  let term_argv = (resolve-terminal-argv)
  let base = ($term_argv | first | path basename)
  let extra = ($term_argv | skip 1)
  if ("--" in $extra) or ("-e" in $extra) {
    return ($term_argv | append $inner_argv)
  }
  match $base {
    "wezterm" | "wezterm-gui" => {
      if ("start" in $extra) {
        $term_argv | append ["--"] | append $inner_argv
      } else {
        $term_argv | append ["start", "--"] | append $inner_argv
      }
    }
    "kitty" | "foot" | "footclient" => ($term_argv | append ["--"] | append $inner_argv)
    "rio" | "ghostty" | "alacritty" | "xterm" | "urxvt" => ($term_argv | append ["-e"] | append $inner_argv)
    _ => ($term_argv | append ["--"] | append $inner_argv)
  }
}

def terminal-wrap-dir-argv [dir: string, inner_argv: list<string> = []]: nothing -> list<string> {
  let term_argv = (resolve-terminal-argv)
  let base = ($term_argv | first | path basename)
  let extra = ($term_argv | skip 1)
  let has_inner = ($inner_argv | is-not-empty)
  match $base {
    "rio" => {
      let with_dir = ($term_argv | append ["--working-dir", $dir])
      if $has_inner { $with_dir | append ["-e"] | append $inner_argv } else { $with_dir }
    }
    "wezterm" | "wezterm-gui" => {
      let with_start = if ("start" in $extra) { $term_argv } else { $term_argv | append ["start"] }
      let with_dir = ($with_start | append ["--cwd", $dir])
      if $has_inner { $with_dir | append ["--"] | append $inner_argv } else { $with_dir }
    }
    "kitty" => {
      let with_dir = ($term_argv | append ["--directory", $dir])
      if $has_inner { $with_dir | append ["--"] | append $inner_argv } else { $with_dir }
    }
    "ghostty" => {
      let with_dir = ($term_argv | append [$"--working-directory=($dir)"])
      if $has_inner { $with_dir | append ["-e"] | append $inner_argv } else { $with_dir }
    }
    "foot" | "footclient" => {
      let with_dir = ($term_argv | append ["--working-directory", $dir])
      if $has_inner { $with_dir | append ["--"] | append $inner_argv } else { $with_dir }
    }
    "alacritty" => {
      let with_dir = ($term_argv | append ["--working-directory", $dir])
      if $has_inner { $with_dir | append ["-e"] | append $inner_argv } else { $with_dir }
    }
    _ => {
      if $has_inner {
        terminal-wrap-argv $inner_argv
      } else {
        $term_argv
      }
    }
  }
}

def spawn-detached [argv: list<string>]: nothing -> nothing {
  if ($argv | is-empty) {
    return
  }

  let resolved = (resolve-argv-executable $argv)

  if (($env.NIRI_SOCKET? | default "") | is-not-empty) and (has-bin "niri") {
    let res = (^niri msg action spawn -- ...$resolved | complete)
    if $res.exit_code == 0 {
      return
    }
  }

  if (($env.DBUS_SESSION_BUS_ADDRESS? | default "") | is-not-empty) and (has-bin "systemd-run") {
    let res = (^systemd-run --user --quiet --collect -- ...$resolved | complete)
    if $res.exit_code == 0 {
      return
    }
  }

  if (has-bin "setsid") {
    try {
      ^setsid -f ...$resolved o> /dev/null e> /dev/null
    }
    return
  }

  let cmd = ($resolved | first)
  let args = ($resolved | skip 1)
  ^$cmd ...$args
}

def hold-prompt [exit_code: int = 0]: nothing -> nothing {
  if not (is-terminal --stdin) {
    return
  }
  print ""
  print "────────────────────────────────────────────────────────────"
  print $"[exit: ($exit_code)] Press Enter to close..."
  try { input | ignore }
}

def run-argv-inline [argv: list<string>, hold: bool]: nothing -> nothing {
  let cmd = ($argv | first)
  let args = ($argv | skip 1)
  print $"▸ ($argv | str join ' ')\n"
  let code = (
    try {
      ^$cmd ...$args
      0
    } catch {|err|
      print -e $"error: ($err.msg)"
      1
    }
  )
  if $hold or $code != 0 {
    hold-prompt $code
  }
}

# --- Mantle interactive search flow ---

def parse-mantle-search-text [stdout: string]: nothing -> list<record> {
  $stdout
  | lines
  | each {|line| $line | str trim }
  | where {|line| $line | is-not-empty }
  | each {|line|
      let parsed = ($line | parse -r '^\[(?P<status>[^\]]+)\]\s+(?P<attr>\S+)\s+bin:(?P<binary>\S+)')
      if ($parsed | is-not-empty) {
        let row = ($parsed | first)
        {
          attr: $row.attr
          binary: $row.binary
          store_path: ""
          status: $row.status
          score: 0
        }
      } else {
        let parts = ($line | split row -r '\s+')
        {
          attr: ($parts | get -o 0 | default $line)
          binary: ($parts | get -o 1 | default "")
          store_path: ""
          status: "index"
          score: 0
        }
      }
    }
}

def query-mantle-packages [query: string]: nothing -> list<record> {
  let json_res = (^mantle search --json --limit 40 -- $query | complete)
  if $json_res.exit_code == 0 and (($json_res.stdout | str trim) | is-not-empty) {
    let parsed = (try { $json_res.stdout | from json } catch { null })
    if $parsed != null {
      let kind = ($parsed | describe)
      if ($kind | str starts-with "table") or ($kind | str starts-with "list") {
        return (
          $parsed
          | each {|r|
              {
                attr: ($r.attr? | default ($r.name? | default ""))
                binary: ($r.binary? | default "")
                store_path: ($r.store_path? | default "")
                status: ($r.status? | default "indexed")
                score: ($r.score? | default 0)
              }
            }
        )
      }
    }
  }

  let text_res = (^mantle search --limit 40 -- $query | complete)
  if $text_res.exit_code == 0 {
    return (parse-mantle-search-text $text_res.stdout)
  }

  []
}

def builtin-mantle-search []: nothing -> nothing {
  let query = (fuzzel-prompt-text "Mantle pkg> " "Search nixpkgs / Mantle store (e.g. ripgrep, jq, fd)")
  if ($query | is-empty) {
    return
  }

  let hits = (query-mantle-packages $query)
  if ($hits | is-empty) {
    notify "Mantle Search" $"No packages matched '($query)'" "low"
    return
  }

  let hit_labels = (
    $hits
    | each {|h|
        let tag = (pad-right $"[($h.status)]" 10)
        let attr = (pad-right $h.attr 28)
        let bin_str = if ($h.binary | is-not-empty) { $"bin: ($h.binary)" } else { "" }
        $"($tag) ($attr) ($bin_str)"
      }
  )

  let picked_idx = (fuzzel-pick $hit_labels "Mantle result> " 96 18)
  if ($picked_idx | is-empty) {
    return
  }

  let pkg = ($hits | get $picked_idx)
  let ops = [
    { op: "run", label: $"󰐊  run      — Ephemeral shell with ($pkg.attr) \(mantle try ($pkg.attr)\)" }
    { op: "add", label: $"󰏗  add      — Add ($pkg.attr) to project devShell \(mantle add ($pkg.attr)\)" }
    { op: "verify", label: $"󰄬  verify   — Store info, NAR verify & binary provenance for ($pkg.attr)" }
  ]

  let op_idx = (fuzzel-pick ($ops | get label) $"($pkg.attr) › " 86 5)
  if ($op_idx | is-empty) {
    return
  }

  let chosen = ($ops | get $op_idx)
  let inner = ((self-argv) | append ["mantle-exec", "--", $chosen.op, $pkg.attr, $pkg.store_path, $pkg.binary])
  spawn-detached (terminal-wrap-argv $inner)
}

# --- Deploy host picker ---

def is-nixos-machine-dir [dir_path: string]: nothing -> bool {
  let cfg_path = ($dir_path | path join "configuration.nix")
  let darwin_cfg = ($dir_path | path join "darwin-configuration.nix")
  if (not ($cfg_path | path exists)) or ($darwin_cfg | path exists) {
    return false
  }
  let text = (try { open --raw $cfg_path } catch { "" })
  not ($text =~ '(?i)hostPlatform\s*=\s*"[^"]*darwin"|darwinModules')
}

def discover-deploy-hosts [current_host: string]: nothing -> list<string> {
  mut hosts = [$current_host]
  let repo_root = ($env.ONIX_CORE_REPO? | default ($env.HOME | path join "git" "onix-core") | str trim)
  let machines_dir = ($repo_root | path join "machines")
  if ($machines_dir | path exists) {
    let dirs = (
      ls $machines_dir
      | where type == "dir"
      | where {|entry| is-nixos-machine-dir $entry.name }
      | get name
      | each {|p| $p | path basename }
      | sort
    )
    for h in $dirs {
      if not ($h in $hosts) {
        $hosts = ($hosts | append $h)
      }
    }
  }
  $hosts
}

def launch-deploy-flow [mode: string, current_host: string, inline: bool]: nothing -> nothing {
  if $inline {
    main deploy-exec $mode $current_host
    return
  }

  let hosts = (discover-deploy-hosts $current_host)
  let labels = (
    $hosts
    | each {|h|
        if $h == $current_host { $"($h)  \(this host\)" } else { $h }
      }
  )
  let prompt = if $mode == "dry-run" { "deploy dry-run › " } else { "deploy smoke › " }
  let picked_idx = (fuzzel-pick $labels $prompt 64 12)
  if ($picked_idx | is-empty) {
    return
  }
  let target_host = ($hosts | get $picked_idx)
  let inner = ((self-argv) | append ["deploy-exec", "--", $mode, $target_host])
  spawn-detached (terminal-wrap-argv $inner)
}

# --- Inline terminal dashboard builtins ---

def builtin-kiln-machines []: nothing -> nothing {
  print "=== Kiln Fleet Status ==="
  let status_res = (^kiln-fleet status | complete)
  if $status_res.exit_code == 0 {
    print ($status_res.stdout | str trim)
  } else {
    print -e ($status_res.stderr | str trim)
  }

  print "\n=== Kiln Fleet Snapshot ==="
  let snap_res = (^kiln-fleet snapshot | complete)
  if $snap_res.exit_code == 0 and (($snap_res.stdout | str trim) | is-not-empty) {
    print ($snap_res.stdout | str trim)
  } else {
    print "(snapshot unavailable or empty)"
  }

  print "\n=== Kiln Rollout Status ==="
  let roll_res = (^kiln-fleet rollout-status | complete)
  if $roll_res.exit_code == 0 and (($roll_res.stdout | str trim) | is-not-empty) {
    print ($roll_res.stdout | str trim)
  } else {
    print "(no active rollouts)"
  }
}

def builtin-cairn-changes []: nothing -> nothing {
  let candidates = [
    ($env.ONIX_CAIRN_ROOT? | default "" | str trim)
    $env.PWD
    ($env.HOME | path join "git" "onix-core")
  ]
  mut root = $env.PWD
  for dir in $candidates {
    if ($dir | is-not-empty) and (($dir | path join ".cairn") | path exists) {
      $root = $dir
      break
    }
  }

  print $"=== Cairn Active Changes \(($root)\) ==="
  let st = (^cairn status --root $root | complete)
  if $st.exit_code == 0 and (($st.stdout | str trim) | is-not-empty) {
    print ($st.stdout | str trim)
  }
  let ch = (^cairn change list --root $root | complete)
  if $ch.exit_code == 0 and (($ch.stdout | str trim) | is-not-empty) {
    print ""
    print ($ch.stdout | str trim)
  } else if $ch.exit_code != 0 {
    print -e ($ch.stderr | str trim)
  }
}

def builtin-swarm-news-feed []: nothing -> nothing {
  print "=== Swarm Newsgroups ==="
  let gr = (^swarm-news groups | complete)
  if $gr.exit_code == 0 {
    print ($gr.stdout | str trim)
  } else {
    print -e ($gr.stderr | str trim)
  }

  for group in ["bots.announce", "bots.general"] {
    print $"\n=== Recent ($group) ==="
    let rd = (^swarm-news read $group --last 10 | complete)
    if $rd.exit_code == 0 and (($rd.stdout | str trim) | is-not-empty) {
      print ($rd.stdout | str trim)
    } else {
      print $"(no recent posts or unreachable for ($group))"
    }
  }
}

def builtin-system-generation []: nothing -> nothing {
  let info = (sys host)
  print "=== Active Host & Generation ==="
  print $"Host:      ($info.hostname? | default 'unknown')"
  print $"OS:        ($info.long_os_version? | default ($info.name? | default 'Linux'))"
  print $"Kernel:    ($info.kernel_version? | default 'unknown')"

  if ("/run/current-system" | path exists) {
    print $"NixOS cur: ('/run/current-system' | path expand)"
  }
  if ("/nix/var/nix/profiles/system" | path exists) {
    print $"Profile:   ('/nix/var/nix/profiles/system' | path expand)"
  }

  print "\n=== Mantle Activation State ==="
  print $"/mantle/store present: ('/mantle/store' | path exists)"
  if (has-bin "mantle") {
    let ms = (^mantle status | complete)
    if $ms.exit_code == 0 {
      print ($ms.stdout | str trim)
    }
  } else {
    print "mantle binary not found in PATH"
  }
}

def builtin-failed-units []: nothing -> nothing {
  print "=== Failed System Units ==="
  let sys_res = (^systemctl list-units --failed --no-pager | complete)
  print ($sys_res.stdout | str trim)

  print "\n=== Failed User Units ==="
  let usr_res = (^systemctl --user list-units --failed --no-pager | complete)
  print ($usr_res.stdout | str trim)
}

def builtin-cloud-hypervisor-status []: nothing -> nothing {
  print "=== Cloud Hypervisor Systemd Units ==="
  if (has-bin "systemctl") {
    let res = (^systemctl list-units "cloud-hypervisor-*" --all --no-pager | complete)
    print ($res.stdout | str trim)
  }

  print "\n=== Active API Sockets ==="
  let socks = (try { glob "/run/cloud-hypervisor-*.sock" } catch { [] })
  if ($socks | is-empty) {
    print "(no /run/cloud-hypervisor-*.sock sockets found)"
  } else {
    for s in $socks { print $"  ($s)" }
  }
}

def builtin-c0sd-status []: nothing -> nothing {
  print "=== c0sd Status ==="
  let c0sd_bin = (which c0sd)
  if ($c0sd_bin | is-not-empty) {
    print $"Binary: ($c0sd_bin | first | get path)"
    let ver = (^c0sd --version | complete)
    if $ver.exit_code == 0 { print ($ver.stdout | str trim) }
  } else {
    print "Binary: c0sd not installed in PATH"
  }

  if (has-bin "systemctl") {
    print "\n=== c0sd Units ==="
    let u = (^systemctl list-units "*c0sd*" --all --no-pager | complete)
    print ($u.stdout | str trim)
  }

  let sdhci = "/sys/bus/pci/drivers/sdhci-pci"
  if ($sdhci | path exists) {
    print $"\n=== SDHCI Controller Driver \(($sdhci)\) ==="
    print (ls -l $sdhci | select name type mode)
  }
}

def builtin-egpu-status []: nothing -> nothing {
  print "=== USB4 / Thunderbolt Devices ==="
  let tb_devs = (try { glob "/sys/bus/thunderbolt/devices/*-*" } catch { [] })
  if ($tb_devs | is-empty) {
    print "(no Thunderbolt/USB4 devices detected)"
  } else {
    for dev in $tb_devs {
      let name = ($dev | path basename)
      let auth_path = ($dev | path join "authorized")
      let dev_name_path = ($dev | path join "device_name")
      let auth = if ($auth_path | path exists) { open --raw $auth_path | str trim } else { "?" }
      let dname = if ($dev_name_path | path exists) { open --raw $dev_name_path | str trim } else { "" }
      print $"  ($name)  authorized=($auth)  ($dname)"
    }
  }

  if (has-bin "lspci") {
    print "\n=== PCI Display / GPU Devices ==="
    let pci = (^lspci -nn | complete)
    let gpus = (
      $pci.stdout
      | lines
      | where {|l| ($l | str lowercase) =~ 'vga|3d|display|nvidia|thunderbolt|usb4' }
    )
    if ($gpus | is-empty) {
      print "(no GPU/USB4 PCI entries matched)"
    } else {
      for g in $gpus { print $"  ($g)" }
    }
  }

  if (has-bin "nvidia-smi") {
    print "\n=== NVIDIA eGPU (nvidia-smi) ==="
    let nv = (^nvidia-smi | complete)
    print ($nv.stdout | str trim)
    if $nv.exit_code != 0 and (($nv.stderr | str trim) | is-not-empty) {
      print -e ($nv.stderr | str trim)
    }
  }
}

def builtin-amd-npu-status []: nothing -> nothing {
  print "=== AMD XDNA NPU Devices ==="
  let accel_devs = (try { glob "/dev/accel/accel*" } catch { [] })
  if ($accel_devs | is-empty) {
    print "/dev/accel/accel*: none present"
  } else {
    print (ls -l /dev/accel | select name type mode)
  }

  let mod_dir = "/sys/module/amdxdna"
  print $"\namdxdna kernel module loaded: ($mod_dir | path exists)"
  let initstate = ($mod_dir | path join "initstate")
  if ($initstate | path exists) {
    print $"initstate: (open --raw $initstate | str trim)"
  }

  if (has-bin "xrt-smi") {
    print "\n=== xrt-smi examine ==="
    let xrt = (^xrt-smi examine | complete)
    print ($xrt.stdout | str trim)
    if $xrt.exit_code != 0 and (($xrt.stderr | str trim) | is-not-empty) {
      print -e ($xrt.stderr | str trim)
    }
  } else {
    print "\n(xrt-smi not in PATH; amd-xdna-runtime exposes /dev/accel/accel0 directly)"
  }
}

# --- Direct interactive / non-terminal builtins ---

def builtin-session-lock []: nothing -> nothing {
  if (has-bin "noctalia") {
    spawn-detached ["noctalia", "msg", "session", "lock"]
  } else if (has-bin "loginctl") {
    spawn-detached ["loginctl", "lock-session"]
  } else {
    notify "Lock Screen" "Neither noctalia nor loginctl is available" "normal"
  }
}

def builtin-theme-toggle []: nothing -> nothing {
  if (has-bin "onix-theme") {
    spawn-detached ["onix-theme", "toggle-mode"]
  } else if (has-bin "noctalia") {
    spawn-detached ["noctalia", "msg", "theme-mode-toggle"]
  } else {
    notify "Theme Toggle" "Neither onix-theme nor noctalia is available" "normal"
  }
}

def builtin-gammastep-toggle []: nothing -> nothing {
  if (has-bin "systemctl") {
    let active = (^systemctl --user is-active gammastep.service | complete)
    if $active.exit_code == 0 {
      ^systemctl --user stop gammastep.service | complete | ignore
      notify "Night Light" "gammastep stopped (daylight mode)" "low"
      return
    }
    let load_state = (^systemctl --user show -P LoadState gammastep.service | complete)
    if $load_state.exit_code == 0 and ($load_state.stdout | str trim) == "loaded" {
      ^systemctl --user start gammastep.service | complete | ignore
      notify "Night Light" "gammastep started (night light enabled)" "low"
      return
    }
  }
  if (has-bin "noctalia") {
    ^noctalia msg nightlight-toggle | complete | ignore
    notify "Night Light" "Toggled Noctalia night light" "low"
  } else {
    notify "Night Light" "No gammastep service or noctalia IPC found" "normal"
  }
}

def builtin-wallpaper-cycle []: nothing -> nothing {
  if (has-bin "noctalia") {
    let res = (^noctalia msg wallpaper-next | complete)
    if $res.exit_code == 0 {
      notify "Wallpaper" "Switched to next wallpaper" "low"
      return
    }
  }
  if (has-bin "wl-walls-ctl") {
    ^wl-walls-ctl next | complete | ignore
    notify "Wallpaper" "Cycled animated wallpaper" "low"
  } else {
    notify "Wallpaper" "Neither noctalia nor wl-walls-ctl responded" "normal"
  }
}

def builtin-tablet-mode-toggle []: nothing -> nothing {
  let state_file = "/run/aspen3-tablet-mode/state"
  let mode = if ($state_file | path exists) {
    open --raw $state_file | str trim
  } else {
    "unknown"
  }
  let res = (^onix-osk toggle | complete)
  if $res.exit_code == 0 {
    notify "Tablet Mode / OSK" $"Toggled on-screen keyboard \(cover state: ($mode)\)" "low"
  } else {
    notify "Tablet Mode / OSK" $"onix-osk failed: ($res.stderr | str trim)" "normal"
  }
}

def builtin-power-profile-picker []: nothing -> nothing {
  let current = (
    if (has-bin "powerprofilesctl") {
      let r = (^powerprofilesctl get | complete)
      if $r.exit_code == 0 { $r.stdout | str trim } else { "" }
    } else {
      ""
    }
  )

  let profiles = [
    { id: "power-saver", desc: "Maximize battery life (low TDP)" }
    { id: "balanced", desc: "Balanced performance and acoustics" }
    { id: "performance", desc: "Full TDP / eGPU docked performance" }
  ]

  let labels = (
    $profiles
    | each {|p|
        let mark = if $p.id == $current { "●" } else { "○" }
        $"($mark)  (pad-right $p.id 14) — ($p.desc)"
      }
  )

  let idx = (fuzzel-pick $labels "power profile › " 76 4)
  if ($idx | is-empty) {
    return
  }

  let selected = ($profiles | get $idx | get id)
  let res = (^powerprofilesctl set $selected | complete)
  if $res.exit_code == 0 {
    notify "Power Profile" $"Switched to ($selected)" "low"
  } else if (has-bin "noctalia") {
    ^noctalia msg power-set $selected | complete | ignore
    notify "Power Profile" $"Requested ($selected) via Noctalia" "low"
  } else {
    notify "Power Profile" $"Failed to set ($selected): ($res.stderr | str trim)" "normal"
  }
}

def builtin-egpu-rescan []: nothing -> nothing {
  if (has-bin "pkexec") and (has-bin "systemctl") {
    let res = (^pkexec systemctl start usb4-pci-rescan.service | complete)
    if $res.exit_code == 0 {
      notify "eGPU Rescan" "Triggered usb4-pci-rescan.service" "low"
    } else {
      notify "eGPU Rescan" $"Rescan failed or cancelled: ($res.stderr | str trim)" "normal"
    }
  } else {
    spawn-detached (terminal-wrap-argv ["sudo", "systemctl", "start", "usb4-pci-rescan.service"])
  }
}

def builtin-bluetooth-menu []: nothing -> nothing {
  if (has-bin "bluetui") {
    spawn-detached (terminal-wrap-argv ["bluetui"])
  } else if (has-bin "bluetoothctl") {
    spawn-detached (terminal-wrap-argv ["bluetoothctl"])
  } else {
    notify "Bluetooth" "Neither bluetui nor bluetoothctl is installed" "normal"
  }
}

def builtin-wifi-menu []: nothing -> nothing {
  if (has-bin "impala") {
    spawn-detached (terminal-wrap-argv ["impala"])
  } else if (has-bin "nmtui") {
    spawn-detached (terminal-wrap-argv ["nmtui"])
  } else if (has-bin "nmcli") {
    let inner = ((self-argv) | append ["run", "hw-wifi", "--inline"])
    spawn-detached (terminal-wrap-argv $inner)
  } else {
    notify "Wi-Fi" "No Wi-Fi tool (impala/nmtui/nmcli) installed" "normal"
  }
}

def builtin-audio-menu []: nothing -> nothing {
  if (has-bin "pwvucontrol") {
    spawn-detached ["pwvucontrol"]
  } else if (has-bin "pavucontrol") {
    spawn-detached ["pavucontrol"]
  } else if (has-bin "wpctl") {
    let inner = ((self-argv) | append ["run", "hw-audio", "--inline"])
    spawn-detached (terminal-wrap-argv $inner)
  } else {
    notify "Audio" "No audio mixer (pwvucontrol/pavucontrol/wpctl) installed" "normal"
  }
}

def builtin-screenshot-region []: nothing -> nothing {
  if (has-bin "onix-screenshot") {
    spawn-detached ["onix-screenshot"]
  } else if (has-bin "screenshot-region") {
    spawn-detached ["screenshot-region"]
  } else {
    notify "Screenshot" "No screenshot helper found in PATH" "normal"
  }
}

def builtin-keybinds-cheatsheet []: nothing -> nothing {
  if (has-bin "onix-keys") {
    spawn-detached ["onix-keys"]
  } else {
    let sibling = ($SELF_DIR | path join "onix-keys.nu")
    if ($sibling | path exists) {
      spawn-detached ["nu", $sibling]
    } else {
      notify "Keybinds" "onix-keys not found in PATH or cockpit directory" "normal"
    }
  }
}

# --- Repository & worktree discovery (bounded depth <= 3) ---

def list-nonhidden-subdirs [dir: string]: nothing -> list<string> {
  if not ($dir | path exists) {
    return []
  }
  try {
    ls --short-names $dir
    | where type == "dir"
    | where {|e| not ($e.name | str starts-with ".") }
    | each {|e| $dir | path join $e.name }
  } catch {
    []
  }
}

def is-git-repo-dir [dir: string]: nothing -> bool {
  ($dir | path join ".git") | path exists
}

def scan-git-repos [root?: string]: nothing -> list<record> {
  let git_root = (
    if ($root | is-not-empty) {
      $root | path expand
    } else {
      $env.ONIX_GIT_ROOT? | default ($env.HOME | path join "git") | str trim | path expand
    }
  )
  if not ($git_root | path exists) {
    return []
  }

  mut repos = []
  for d1 in (list-nonhidden-subdirs $git_root) {
    if (is-git-repo-dir $d1) {
      $repos = ($repos | append $d1)
      continue
    }
    for d2 in (list-nonhidden-subdirs $d1) {
      if (is-git-repo-dir $d2) {
        $repos = ($repos | append $d2)
        continue
      }
      for d3 in (list-nonhidden-subdirs $d2) {
        if (is-git-repo-dir $d3) {
          $repos = ($repos | append $d3)
        }
      }
    }
  }

  $repos
  | uniq
  | each {|p|
      let rel = (try { $p | path relative-to $git_root } catch { $p | path basename })
      {
        name: $rel
        path: $p
      }
    }
  | sort-by name
}

# --- Interactive Mantle Workflow sub-menu ---

def repo-has-workflows [dir: string]: nothing -> bool {
  if not ($dir | path exists) {
    return false
  }
  let wf_dir = ($dir | path join "workflows")
  if ($wf_dir | path exists) {
    let direct = (try { glob ($wf_dir | path join "*.ncl") } catch { [] })
    if ($direct | is-not-empty) {
      return true
    }
    let nested = (try { glob ($wf_dir | path join "**" "*.ncl") } catch { [] })
    if ($nested | is-not-empty) {
      return true
    }
  }
  let eval_wf_dir = ($dir | path join "evals" "workflows")
  if ($eval_wf_dir | path exists) {
    let eval_hits = (try { glob ($eval_wf_dir | path join "*.ncl") } catch { [] })
    if ($eval_hits | is-not-empty) {
      return true
    }
  }
  let root_wf = (try { glob ($dir | path join "*.workflow.ncl") } catch { [] })
  ($root_wf | is-not-empty)
}

def repo-project-checks-file [repo: string]: nothing -> string {
  let primary = ($repo | path join "mantle.ncl")
  if ($primary | path exists) {
    return $primary
  }
  let desktop = ($repo | path join "modules" "onix-desktop" "onix-desktop.ncl")
  if ($desktop | path exists) {
    return $desktop
  }
  ""
}

def query-mantle-workflows [repo: string]: nothing -> list<record> {
  let res = (run-bounded "5" ["mantle", "workflow", "list", "--root", $repo, "--json"])
  if $res.exit_code != 0 or (($res.stdout | str trim) | is-empty) {
    return []
  }
  let parsed = (try { $res.stdout | from json } catch { null })
  if $parsed == null {
    return []
  }
  let wf_list = ($parsed.workflows? | default [])
  $wf_list
  | each {|w|
      {
        name: ($w.name? | default "" | into string)
        path: ($w.path? | default "" | into string)
        source: ($w.source? | default "workflows" | into string)
        description: ($w.description? | default "" | into string)
      }
    }
  | where {|w| $w.name | is-not-empty }
}

def builtin-mantle-workflows []: nothing -> nothing {
  mut repo = ""
  let env_root = ($env.ONIX_WORKFLOW_ROOT? | default "" | str trim)
  if ($env_root | is-not-empty) and ($env_root | path exists) {
    $repo = ($env_root | path expand)
  } else if (repo-has-workflows $env.PWD) {
    $repo = $env.PWD
  } else {
    let candidates = (scan-git-repos | where {|r| repo-has-workflows $r.path })
    if ($candidates | is-empty) {
      if ((repo-project-checks-file $env.PWD) | is-not-empty) {
        $repo = $env.PWD
      } else {
        notify "Mantle Workflows" "No repos with workflows/*.ncl, evals/workflows/*.ncl, or *.workflow.ncl found" "low"
        return
      }
    } else if ($candidates | length) == 1 {
      $repo = ($candidates | first | get path)
    } else {
      let repo_rows = (
        $candidates
        | each {|r|
            let title = (pad-right $"󰙅  ($r.name)" 32)
            {
              display: $"($title) — ($r.path)"
              search: $"($r.name) ($r.path)"
            }
          }
      )
      let r_idx = (fuzzel-pick-searchable $repo_rows "workflow repo › " 100 16)
      if ($r_idx | is-empty) {
        return
      }
      $repo = ($candidates | get $r_idx | get path)
    }
  }

  let workflows = (query-mantle-workflows $repo)
  let checks_file = (repo-project-checks-file $repo)
  if ($workflows | is-empty) {
    if ($checks_file | is-not-empty) {
      let inner = ((self-argv) | append ["workflow-exec", "--", "project-checks", $repo, ""])
      spawn-detached (terminal-wrap-argv $inner)
      return
    }
    notify "Mantle Workflows" $"No workflows discovered in ($repo)" "low"
    return
  }

  let wf_rows = (
    $workflows
    | each {|w|
        let src = (pad-right $"[($w.source)]" 16)
        let nm = (pad-right $w.name 30)
        let flat_desc = ($w.description | str replace -ra '\s+' ' ' | str trim)
        let short_desc = if ($flat_desc | str length -g) > 90 {
          $"($flat_desc | str substring 0..87)..."
        } else {
          $flat_desc
        }
        {
          display: $"($src) ($nm) ($short_desc)"
          search: $"($w.name) ($w.path) ($w.source) ($flat_desc)"
        }
      }
  )

  let wf_idx = (fuzzel-pick-searchable $wf_rows $"workflows \(($repo | path basename)\) › " 110 18)
  if ($wf_idx | is-empty) {
    return
  }

  let wf = ($workflows | get $wf_idx)
  let checks_file = (repo-project-checks-file $repo)
  mut ops = [
    { op: "check", label: $"󰄬  check           — Validate & lint ($wf.name) \(mantle workflow check --json\)" }
    { op: "run", label: $"󰐊  run             — Execute ($wf.name) in terminal \(--allow-local-effects --progress text\)" }
  ]
  if ($checks_file | is-not-empty) {
    $ops = ($ops | append { op: "project-checks", label: $"󰙅  project-checks  — Project colocated checks DAG \(($checks_file | path basename)\)" })
  }

  let op_idx = (fuzzel-pick ($ops | get label) $"($wf.name) › " 96 5)
  if ($op_idx | is-empty) {
    return
  }

  let chosen = ($ops | get $op_idx)
  let inner = ((self-argv) | append ["workflow-exec", "--", $chosen.op, $repo, $wf.name])
  spawn-detached (terminal-wrap-argv $inner)
}

# --- Interactive Live Fleet / Kiln / Lattice Picker ---

def copy-to-clipboard [text: string, title: string, detail: string]: nothing -> nothing {
  if (has-bin "wl-copy") {
    try { $text | ^wl-copy o> /dev/null e> /dev/null }
  }
  notify $title $detail "low"
}

def claim-scope-summary [claim: record]: nothing -> string {
  let scopes = ($claim.scopes? | default [])
  if ($scopes | is-not-empty) {
    let kind = ($scopes | describe)
    if ($kind | str starts-with "list") {
      return ($scopes | each {|s| $s | into string } | str join ", ")
    }
  }
  let scope = ($claim.scope? | default "" | into string | str trim)
  let target = ($claim.target? | default ($claim.repo? | default ($claim.repository? | default "")) | into string | str trim)
  if ($target | is-not-empty) and ($scope | is-not-empty) {
    if ($scope | str contains $target) { $scope } else { $"($target) ($scope)" }
  } else if ($scope | is-not-empty) {
    $scope
  } else if ($target | is-not-empty) {
    $target
  } else {
    ($claim.id? | default ($claim.claim_id? | default "claim") | into string)
  }
}

def query-kiln-claims []: nothing -> list<record> {
  if not (has-bin "kiln-fleet") {
    return []
  }
  let res = (run-bounded "2" ["kiln-fleet", "claims"])
  if $res.exit_code != 0 or (($res.stdout | str trim) | is-empty) {
    return []
  }
  let parsed = (try { $res.stdout | from json } catch { null })
  if $parsed == null {
    return []
  }
  let kind = ($parsed | describe)
  let rows = if ($kind | str starts-with "list") or ($kind | str starts-with "table") {
    $parsed
  } else {
    $parsed.claims? | default []
  }
  $rows
  | each {|c|
      let id = ($c.id? | default ($c.claim_id? | default "") | into string)
      let scope = (claim-scope-summary $c)
      let holder = ($c.holder? | default ($c.session? | default ($c.tool? | default "unknown")) | into string)
      let purpose = ($c.purpose? | default "" | into string | str replace -ra '\s+' ' ' | str trim)
      let tag = (pad-right "[claim]" 10)
      let sc_pad = (pad-right $scope 30)
      let extra = if ($purpose | is-not-empty) { $"($holder) — ($purpose)" } else { $holder }
      {
        kind: "claim"
        target: (if ($id | is-not-empty) { $id } else { $scope })
        copy_text: (if ($id | is-not-empty) { $id } else { $scope })
        display: $"($tag) ($sc_pad) ($extra)"
        search: $"claim ($id) ($scope) ($holder) ($purpose)"
        data: $c
      }
    }
}

def normalize-machine-entries [rows: list<record>]: nothing -> list<record> {
  $rows
  | each {|m|
      let name = ($m.machine? | default ($m.name? | default ($m.host? | default "unknown")) | into string)
      let health = ($m.health? | default ($m.status? | default ($m.state? | default "unknown")) | into string)
      let state = ($m.state? | default "" | into string)
      let draining = ($m.draining? | default false)
      let drain_tag = if $draining { " draining" } else { "" }
      let active_count = (try { $m.active_attempts? | default [] | length } catch { 0 })
      let detail = if ($m.ready_work? != null) {
        $"claims=($m.claims? | default 0) ready=($m.ready_work? | default 0) attempts=($m.attempts? | default 0)"
      } else {
        $"state=($state) active=($active_count)($drain_tag)"
      }
      let tag = (pad-right "[machine]" 10)
      let nm_pad = (pad-right $name 22)
      let hl_pad = (pad-right $"[($health)]" 14)
      {
        kind: "machine"
        target: $name
        copy_text: $name
        display: $"($tag) ($nm_pad) ($hl_pad) ($detail)"
        search: $"machine host ($name) ($health) ($state) ($detail)"
        data: $m
      }
    }
}

def extract-machines-list [parsed: any]: nothing -> list<record> {
  if $parsed == null {
    return []
  }
  let kind = ($parsed | describe)
  if ($kind | str starts-with "list") or ($kind | str starts-with "table") {
    return $parsed
  }
  let m = ($parsed.machines? | default null)
  if $m == null {
    return []
  }
  let mkind = ($m | describe)
  if ($mkind | str starts-with "list") or ($mkind | str starts-with "table") {
    return $m
  }
  let nested = ($m.machines? | default null)
  if $nested != null {
    let nkind = ($nested | describe)
    if ($nkind | str starts-with "list") or ($nkind | str starts-with "table") {
      return $nested
    }
  }
  []
}

def query-kiln-machines []: nothing -> list<record> {
  mut raw_machines = []
  mut seen = []

  if (has-bin "kiln-fleet") {
    let st_res = (run-bounded "1.0" ["kiln-fleet", "status", "--format", "json"])
    if $st_res.exit_code == 0 and (($st_res.stdout | str trim) | is-not-empty) {
      let parsed = (try { $st_res.stdout | from json } catch { null })
      if $parsed != null and (($parsed.machine? | default "") | is-not-empty) {
        let host = ($parsed.machine | into string | str trim)
        $seen = ($seen | append $host)
        $raw_machines = ($raw_machines | append {
          machine: $host
          health: "available"
          state: "kiln-server"
          claims: ($parsed.claims? | default 0)
          ready_work: ($parsed.ready_work? | default 0)
          attempts: ($parsed.attempts? | default 0)
          open_decisions: ($parsed.open_decisions? | default 0)
        })
      }
    }
  }

  let local_host = (resolve-hostname)
  for host in (discover-deploy-hosts $local_host) {
    if ($host | is-not-empty) and ($host != "unknown") and (not ($host in $seen)) {
      $seen = ($seen | append $host)
      $raw_machines = ($raw_machines | append {
        machine: $host
        health: "configured"
        state: (if $host == $local_host { "local" } else { "fleet" })
      })
    }
  }

  if ($raw_machines | is-not-empty) {
    normalize-machine-entries $raw_machines
  } else {
    []
  }
}

def format-lattice-run-item [run_id: string, wf_name: string, status: string, raw: record]: nothing -> record {
  let tag = (pad-right "[lattice]" 10)
  let id_pad = (pad-right $"#($run_id)" 8)
  let wf_pad = (pad-right $wf_name 36)
  {
    kind: "lattice"
    target: $run_id
    copy_text: $run_id
    display: $"($tag) ($id_pad) ($wf_pad) [($status)]"
    search: $"lattice run ($run_id) ($wf_name) ($status)"
    data: $raw
  }
}

def query-lattice-runs []: nothing -> list<record> {
  if not (has-bin "lattice") {
    return []
  }
  let j_res = (run-bounded "2" ["lattice", "runs", "list", "--output", "json"])
  if $j_res.exit_code == 0 and (($j_res.stdout | str trim) | is-not-empty) {
    let parsed = (try { $j_res.stdout | from json } catch { null })
    if $parsed != null {
      let kind = ($parsed | describe)
      if ($kind | str starts-with "list") or ($kind | str starts-with "table") {
        return (
          $parsed
          | sort-by {|r| try { $r.run_id | into int } catch { 0 } } --reverse
          | first 25
          | each {|r|
              let rid = ($r.run_id? | default "" | into string)
              let wf = ($r.workflow_name? | default "unknown" | into string)
              let st = ($r.status? | default "unknown" | into string)
              format-lattice-run-item $rid $wf $st $r
            }
        )
      }
    }
  }

  let t_res = (run-bounded "2" ["lattice", "runs", "list"])
  if $t_res.exit_code == 0 and (($t_res.stdout | str trim) | is-not-empty) {
    return (
      $t_res.stdout
      | lines
      | each {|line| $line | str trim }
      | where {|line| $line | is-not-empty }
      | reverse
      | first 25
      | each {|line|
          let parsed = ($line | parse -r '^run\s+(?P<id>\S+)\s*\|\s*(?P<wf>[^|]+)\|\s*(?P<status>[^|]+)')
          if ($parsed | is-not-empty) {
            let row = ($parsed | first)
            let rid = ($row.id | str trim)
            let wf = ($row.wf | str trim)
            let st = ($row.status | str trim)
            format-lattice-run-item $rid $wf $st { run_id: $rid, workflow_name: $wf, status: $st }
          } else {
            format-lattice-run-item "" $line "raw" { line: $line }
          }
        }
      | where {|item| ($item.target | is-not-empty) or ($item.display | is-not-empty) }
    )
  }

  []
}

def collect-fleet-live-items []: nothing -> list<record> {
  let claims = (query-kiln-claims)
  let machines = (query-kiln-machines)
  let runs = (query-lattice-runs)
  $claims | append $machines | append $runs
}

def builtin-fleet-live-picker []: nothing -> nothing {
  let items = (collect-fleet-live-items)
  if ($items | is-empty) {
    notify "Fleet Live Picker" "No live Kiln claims, machines, or Lattice runs available" "low"
    return
  }

  let rows = ($items | each {|it| { display: $it.display, search: $it.search } })
  let picked_idx = (fuzzel-pick-searchable $rows "fleet live › " 110 20)
  if ($picked_idx | is-empty) {
    return
  }

  let item = ($items | get $picked_idx)
  match $item.kind {
    "claim" => {
      let ops = [
        { op: "inspect", label: $"󰋼  Inspect claim details in terminal \(($item.target)\)" }
        { op: "fleet", label: "󰒋  Open full Kiln fleet status & snapshot" }
        { op: "copy", label: $"󰆏  Copy claim identifier \(($item.copy_text)\)" }
      ]
      let op_idx = (fuzzel-pick ($ops | get label) "claim › " 86 5)
      if ($op_idx | is-empty) {
        return
      }
      match ($ops | get $op_idx | get op) {
        "inspect" => {
          let inner = ((self-argv) | append ["fleet-exec", "--", "inspect-claim", $item.target])
          spawn-detached (terminal-wrap-argv $inner)
        }
        "fleet" => {
          let inner = ((self-argv) | append ["run", "fleet-kiln-machines", "--inline"])
          spawn-detached (terminal-wrap-argv $inner)
        }
        "copy" => {
          copy-to-clipboard $item.copy_text "Kiln Claim" $"Copied: ($item.copy_text)"
        }
      }
    }
    "machine" => {
      let host = $item.target
      mut ops = []
      if (has-bin "rex-niri") or (has-bin "rex-attach") or (has-bin "rex") {
        $ops = ($ops | append { op: "rex", label: $"󰘳  Jump to ($host) via Rex" })
      }
      if (has-bin "herdr") {
        $ops = ($ops | append { op: "herdr", label: $"󰆍  List Herdr workspaces on ($host)" })
      } else if (has-bin "herdr-app") {
        $ops = ($ops | append { op: "herdr-app", label: "󰆍  Open Herdr desktop app" })
      }
      $ops = ($ops | append { op: "inspect", label: $"󰋼  Inspect ($host) Kiln status in terminal" })
      $ops = ($ops | append { op: "copy", label: $"󰆏  Copy hostname \(($host)\)" })

      let op_idx = (fuzzel-pick ($ops | get label) $"machine ($host) › " 86 6)
      if ($op_idx | is-empty) {
        return
      }
      match ($ops | get $op_idx | get op) {
        "rex" => {
          if (has-bin "rex-niri") {
            spawn-detached ["rex-niri", "open", $host]
          } else if (has-bin "rex-attach") {
            spawn-detached (terminal-wrap-argv ["rex-attach", "--host", $host])
          } else {
            let inner = ((self-argv) | append ["fleet-exec", "--", "rex-host", $host])
            spawn-detached (terminal-wrap-argv $inner)
          }
        }
        "herdr" => {
          let inner = ((self-argv) | append ["fleet-exec", "--", "herdr-machine", $host])
          spawn-detached (terminal-wrap-argv $inner)
        }
        "herdr-app" => {
          spawn-detached ["herdr-app"]
        }
        "inspect" => {
          let inner = ((self-argv) | append ["fleet-exec", "--", "inspect-machine", $host])
          spawn-detached (terminal-wrap-argv $inner)
        }
        "copy" => {
          copy-to-clipboard $host "Fleet Machine" $"Copied hostname: ($host)"
        }
      }
    }
    "lattice" => {
      let rid = $item.target
      let ops = [
        { op: "show", label: $"󰋼  Inspect run evidence \(lattice runs show ($rid)\)" }
        { op: "query-status", label: $"󰍉  Query run status \(lattice runs query ($rid) status\)" }
        { op: "query-full", label: $"󰍉  Query full run state \(lattice runs query ($rid) full\)" }
        { op: "copy", label: $"󰆏  Copy run ID \(($rid)\)" }
      ]
      let op_idx = (fuzzel-pick ($ops | get label) $"lattice #($rid) › " 86 5)
      if ($op_idx | is-empty) {
        return
      }
      match ($ops | get $op_idx | get op) {
        "show" => {
          let inner = ((self-argv) | append ["fleet-exec", "--", "lattice-show", $rid])
          spawn-detached (terminal-wrap-argv $inner)
        }
        "query-status" => {
          let inner = ((self-argv) | append ["fleet-exec", "--", "lattice-query", $rid, "status"])
          spawn-detached (terminal-wrap-argv $inner)
        }
        "query-full" => {
          let inner = ((self-argv) | append ["fleet-exec", "--", "lattice-query", $rid, "full"])
          spawn-detached (terminal-wrap-argv $inner)
        }
        "copy" => {
          copy-to-clipboard $rid "Lattice Run" $"Copied run ID: ($rid)"
        }
      }
    }
  }
}

# --- Project & Worktree Launcher ---

def parse-git-worktrees [stdout: string]: nothing -> list<record> {
  mut out = []
  mut cur_path = ""
  mut cur_head = ""
  mut cur_branch = ""
  mut cur_detached = false
  mut cur_bare = false

  for raw_line in ($stdout | lines) {
    let line = ($raw_line | str trim)
    if ($line | is-empty) {
      if ($cur_path | is-not-empty) {
        $out = ($out | append {
          path: $cur_path
          head: $cur_head
          branch: $cur_branch
          detached: $cur_detached
          bare: $cur_bare
        })
        $cur_path = ""
        $cur_head = ""
        $cur_branch = ""
        $cur_detached = false
        $cur_bare = false
      }
      continue
    }

    if ($line | str starts-with "worktree ") {
      $cur_path = ($line | str substring 9.. | str trim)
    } else if ($line | str starts-with "HEAD ") {
      $cur_head = ($line | str substring 5.. | str trim)
    } else if ($line | str starts-with "branch ") {
      $cur_branch = ($line | str substring 7.. | str replace "refs/heads/" "" | str trim)
    } else if $line == "detached" {
      $cur_detached = true
    } else if $line == "bare" {
      $cur_bare = true
    }
  }

  if ($cur_path | is-not-empty) {
    $out = ($out | append {
      path: $cur_path
      head: $cur_head
      branch: $cur_branch
      detached: $cur_detached
      bare: $cur_bare
    })
  }
  $out
}

def infer-repo-slug [repo_path: string, rel_name: string]: nothing -> string {
  let rem = (run-bounded "1.5" ["git", "-C", $repo_path, "remote", "get-url", "origin"])
  if $rem.exit_code == 0 {
    let url = ($rem.stdout | str trim)
    let parsed = ($url | parse -r '(?P<org>[^/:]+)/(?P<repo>[^/]+?)(?:\.git)?$')
    if ($parsed | is-not-empty) {
      let row = ($parsed | first)
      return $"($row.org)/($row.repo)"
    }
  }
  let parts = ($rel_name | split row "/" | where {|p| $p | is-not-empty })
  if ($parts | length) >= 2 {
    let tail = ($parts | last 2)
    $"($tail | get 0)/($tail | get 1)"
  } else {
    $rel_name
  }
}

def detect-devshell-mode [dir: string]: nothing -> string {
  if (has-bin "mantle") and (
    (($dir | path join "mantle-project.ncl") | path exists)
    or (($dir | path join "crunch.ncl") | path exists)
    or (($dir | path join ".mantle" "devshell-lock") | path exists)
  ) {
    return "mantle-develop"
  }
  if (($dir | path join "mantle.devshell.ncl") | path exists) and (($dir | path join "scripts" "mantle_shell.nu") | path exists) {
    return "mantle-shell-script"
  }
  if (has-bin "mantle") and (($dir | path join "flake.nix") | path exists) {
    return "mantle-develop"
  }
  ""
}

def builtin-project-worktree-launch []: nothing -> nothing {
  let repos = (scan-git-repos)
  if ($repos | is-empty) {
    notify "Project Launcher" "No git repositories found under ~/git" "low"
    return
  }

  let repo_rows = (
    $repos
    | each {|r|
        let ds_mode = (detect-devshell-mode $r.path)
        let badge = if ($ds_mode | is-not-empty) { " [mantle]" } else { "" }
        let title = (pad-right $"󰊢  ($r.name)($badge)" 40)
        {
          display: $"($title) — ($r.path)"
          search: $"($r.name) ($r.path) ($badge)"
        }
      }
  )

  let repo_idx = (fuzzel-pick-searchable $repo_rows "project › " 106 18)
  if ($repo_idx | is-empty) {
    return
  }

  let repo = ($repos | get $repo_idx)
  let wt_res = (run-bounded "2" ["git", "-C", $repo.path, "worktree", "list", "--porcelain"])
  let parsed_wts = if $wt_res.exit_code == 0 {
    parse-git-worktrees $wt_res.stdout
  } else {
    []
  }
  let worktrees = if ($parsed_wts | is-not-empty) {
    $parsed_wts
  } else {
    [{ path: $repo.path, head: "", branch: "HEAD", detached: false, bare: false }]
  }

  let wt_rows = (
    $worktrees
    | each {|w|
        let label = if ($w.branch | is-not-empty) {
          $w.branch
        } else if $w.detached {
          let short_head = if ($w.head | str length -g) > 8 {
            $w.head | str substring 0..7
          } else {
            $w.head
          }
          $"detached@($short_head)"
        } else if $w.bare {
          "(bare)"
        } else {
          "HEAD"
        }
        let col = (pad-right $"󰘬  ($label)" 32)
        {
          display: $"($col) — ($w.path)"
          search: $"($label) ($w.path) ($w.head)"
        }
      }
    | append {
        display: "󰐕  + Create new worktree (onix-worktree-gc new)"
        search: "create new worktree onix-worktree-gc add"
      }
  )

  let wt_idx = (fuzzel-pick-searchable $wt_rows $"worktree \(($repo.name)\) › " 110 16)
  if ($wt_idx | is-empty) {
    return
  }

  mut target_dir = ""
  if $wt_idx < ($worktrees | length) {
    $target_dir = ($worktrees | get $wt_idx | get path)
  } else {
    if not (has-bin "onix-worktree-gc") {
      notify "Worktree Launcher" "onix-worktree-gc is not installed in PATH" "normal"
      return
    }
    let slug = (fuzzel-prompt-text "worktree slug › " "e.g. feat-cockpit-ux")
    if ($slug | is-empty) {
      return
    }
    if not ($slug =~ '^[A-Za-z0-9][A-Za-z0-9._-]*$') {
      notify "Worktree Launcher" $"Invalid worktree slug: ($slug)" "normal"
      return
    }
    let org_repo = (infer-repo-slug $repo.path $repo.name)
    if not ($org_repo | str contains "/") {
      notify "Worktree Launcher" $"Repository '($org_repo)' lacks an <org>/<repo> slug for onix-worktree-gc new" "normal"
      return
    }
    let custom_git_root = ($env.ONIX_GIT_ROOT? | default "" | str trim)
    let gc_argv = if ($custom_git_root | is-not-empty) {
      ["onix-worktree-gc", "new", $org_repo, $slug, "--roots", $repo.path, "--json"]
    } else {
      ["onix-worktree-gc", "new", $org_repo, $slug, "--json"]
    }
    let create_res = (run-bounded "15" $gc_argv)
    if $create_res.exit_code != 0 {
      notify "Worktree Launcher" $"onix-worktree-gc new failed: ($create_res.stderr | str trim)" "normal"
      return
    }
    let created = (try { $create_res.stdout | from json } catch { null })
    let created_path = if $created != null {
      $created.worktree_path? | default ($created.path? | default "") | into string | str trim
    } else {
      ""
    }
    if ($created_path | is-empty) or (not ($created_path | path exists)) {
      notify "Worktree Launcher" $"Worktree created but path could not be resolved from output" "normal"
      return
    }
    $target_dir = $created_path
  }

  let devshell_mode = (detect-devshell-mode $target_dir)
  if ($devshell_mode | is-not-empty) {
    let dev_label = if $devshell_mode == "mantle-shell-script" {
      $"󰏗  Open terminal with mantle_shell.nu \(($target_dir | path basename)\)"
    } else {
      $"󰏗  Open terminal with mantle develop \(($target_dir | path basename)\)"
    }
    let launch_modes = [
      $"󰆍  Open terminal in ($target_dir | path basename)"
      $dev_label
    ]
    let mode_idx = (fuzzel-pick $launch_modes "launch › " 86 4)
    if ($mode_idx | is-empty) {
      return
    }
    if $mode_idx == 1 {
      let inner = ((self-argv) | append ["project-exec", "--", $devshell_mode, $target_dir])
      spawn-detached (terminal-wrap-dir-argv $target_dir $inner)
      return
    }
  }

  spawn-detached (terminal-wrap-dir-argv $target_dir)
}

# --- Unified 2-Keystroke Capture Sub-Menu ---

def builtin-capture-hub []: nothing -> nothing {
  mut items = []

  if (has-bin "onix-screenshot") {
    $items = ($items | append {
      label: "󰹑  Region Screenshot"
      desc: "Select a screen region and annotate with Satty"
      argv: ["onix-screenshot"]
      keywords: "region screenshot snip slurp grim satty"
    })
  } else if (has-bin "screenshot-region") {
    $items = ($items | append {
      label: "󰹑  Region Screenshot"
      desc: "Select a screen region and annotate with Satty"
      argv: ["screenshot-region"]
      keywords: "region screenshot snip slurp grim satty"
    })
  }

  if (has-bin "screenshot-screen-edit") {
    $items = ($items | append {
      label: "󰍹  Screen + Edit"
      desc: "Capture full screen and open in Satty editor"
      argv: ["screenshot-screen-edit"]
      keywords: "screen fullscreen edit annotate satty"
    })
  }

  if (has-bin "onix-sketch-swarm") {
    $items = ($items | append {
      label: "󰏪  Sketch to Swarm"
      desc: "Capture tablet sketch + voice intent into Cairn change"
      argv: ["onix-sketch-swarm", "--region", "--voice"]
      keywords: "sketch swarm pen tablet rnote cairn"
    })
  } else if (has-bin "sketch-to-swarm") {
    $items = ($items | append {
      label: "󰏪  Sketch to Swarm"
      desc: "Capture tablet sketch + voice intent into Cairn change"
      argv: ["sketch-to-swarm"]
      keywords: "sketch swarm pen tablet rnote cairn"
    })
  }

  if (has-bin "onix-voice-capture") {
    $items = ($items | append {
      label: "󰍬  Voice Dictate"
      desc: "Start/stop Earwig dictation (onix-voice-capture)"
      argv: ["onix-voice-capture"]
      keywords: "voice dictate speech earwig mic note"
    })
    $items = ($items | append {
      label: "󰏫  Type Note"
      desc: "Type a quick note to clipboard, Mneme, or Swarm"
      argv: ["onix-voice-capture", "--type"]
      keywords: "type note text mneme inbox"
    })
  }

  if (has-bin "record-region") {
    $items = ($items | append {
      label: "󰑋  Record Region"
      desc: "Select a screen region and start video recording"
      argv: ["record-region"]
      keywords: "record video screencast region start"
    })
  }

  if (has-bin "record-stop") {
    $items = ($items | append {
      label: "󰓛  Stop Recording"
      desc: "Stop active screen recording and finalize video"
      argv: ["record-stop"]
      keywords: "stop recording video screencast finish"
    })
  }

  if ($items | is-empty) {
    notify "Capture Hub" "No screenshot, voice, sketch, or recording helpers found in PATH" "low"
    return
  }

  let rows = (
    $items
    | each {|it|
        let title = (pad-right $it.label 28)
        let disp = $"($title) — ($it.desc)"
        {
          display: $disp
          search: $"($disp) ($it.keywords)"
        }
      }
  )

  let picked_idx = (fuzzel-pick-searchable $rows "capture › " 92 10)
  if ($picked_idx | is-empty) {
    return
  }

  spawn-detached ($items | get $picked_idx | get argv)
}

# --- Action execution dispatcher ---

def execute-builtin-inline [name: string, hold: bool]: nothing -> nothing {
  match $name {
    "kiln-machines" => { builtin-kiln-machines }
    "cairn-changes" => { builtin-cairn-changes }
    "swarm-news-feed" => { builtin-swarm-news-feed }
    "system-generation" => { builtin-system-generation }
    "failed-units" => { builtin-failed-units }
    "cloud-hypervisor-status" => { builtin-cloud-hypervisor-status }
    "c0sd-status" => { builtin-c0sd-status }
    "egpu-status" => { builtin-egpu-status }
    "amd-npu-status" => { builtin-amd-npu-status }
    "wifi-menu" => { run-argv-inline ["nmcli", "dev", "wifi", "list"] true; return }
    "audio-menu" => { run-argv-inline ["wpctl", "status"] true; return }
    _ => {
      print -e $"Unknown inline builtin: ($name)"
    }
  }
  if $hold {
    hold-prompt 0
  }
}

def execute-action [action: record, current_host: string, inline: bool, force: bool = false]: nothing -> nothing {
  if (not $inline) and ($action.confirm? | default false) {
    if not (fuzzel-confirm $action.label) {
      return
    }
  }

  let mode = $action.mode
  let hold = ($action.hold? | default false)
  let force_flags = if $force { ["--force"] } else { [] }

  if $mode == "exec" {
    if $inline {
      run-argv-inline $action.command $hold
    } else {
      spawn-detached $action.command
    }
    return
  }

  if $mode == "terminal" {
    if $inline {
      run-argv-inline $action.command $hold
    } else {
      let inner = ((self-argv) | append ["run", $action.id, "--inline"] | append $force_flags)
      spawn-detached (terminal-wrap-argv $inner)
    }
    return
  }

  if $mode == "builtin" {
    let handler = ($action.builtin? | default "")
    if ($handler in $TERMINAL_BUILTINS) {
      if $inline {
        execute-builtin-inline $handler $hold
      } else {
        let inner = ((self-argv) | append ["run", $action.id, "--inline"] | append $force_flags)
        spawn-detached (terminal-wrap-argv $inner)
      }
      return
    }

    match $handler {
      "mantle-search" => { builtin-mantle-search }
      "mantle-workflows" => { builtin-mantle-workflows }
      "fleet-live-picker" => { builtin-fleet-live-picker }
      "project-worktree-launch" => { builtin-project-worktree-launch }
      "capture-hub" => { builtin-capture-hub }
      "onix-deploy-dry-run" => { launch-deploy-flow "dry-run" $current_host $inline }
      "onix-deploy-smoke" => { launch-deploy-flow "smoke" $current_host $inline }
      "session-lock" => { builtin-session-lock }
      "theme-toggle" => { builtin-theme-toggle }
      "gammastep-toggle" => { builtin-gammastep-toggle }
      "wallpaper-cycle" => { builtin-wallpaper-cycle }
      "tablet-mode-toggle" => { builtin-tablet-mode-toggle }
      "power-profile-picker" => { builtin-power-profile-picker }
      "egpu-rescan" => { builtin-egpu-rescan }
      "bluetooth-menu" => { builtin-bluetooth-menu }
      "wifi-menu" => {
        if $inline {
          execute-builtin-inline "wifi-menu" true
        } else {
          builtin-wifi-menu
        }
      }
      "audio-menu" => {
        if $inline {
          execute-builtin-inline "audio-menu" true
        } else {
          builtin-audio-menu
        }
      }
      "screenshot-region" => { builtin-screenshot-region }
      "keybinds-cheatsheet" => { builtin-keybinds-cheatsheet }
      _ => {
        notify "Onix Cockpit" $"Unhandled builtin handler: ($handler)" "normal"
      }
    }
  }
}

# --- Interactive palette views ---

def show-flat-palette [categories: list<record>, prompt: string, host: string]: nothing -> nothing {
  let actions = (flatten-actions $categories)
  if ($actions | is-empty) {
    notify "Onix Cockpit" $"No available actions on host ($host)" "low"
    return
  }

  let rows = (
    $actions
    | each {|a|
        let cat = (pad-right $"[($a.category_label)]" 22)
        let title = (pad-right $"($a.icon)  ($a.label)" 34)
        let disp = $"($cat) ($title) — ($a.description)"
        let kws = ($a.keywords? | default [] | str join " ")
        {
          display: $disp
          search: $"($disp) ($a.id) ($a.capability) ($kws)"
        }
      }
  )

  let picked_idx = (fuzzel-pick-searchable $rows $prompt 110 20)
  if ($picked_idx | is-empty) {
    return
  }
  execute-action ($actions | get $picked_idx) $host false
}

def show-category-menu [cat: record, host: string, allow_back: bool]: nothing -> string {
  mut entries = []
  mut rows = []

  if $allow_back {
    $rows = ($rows | append { display: "󰁍  Back to Categories", search: "back categories return" })
  }

  for act in $cat.actions {
    $entries = ($entries | append $act)
    let title = (pad-right $"($act.icon)  ($act.label)" 34)
    let disp = $"($title) — ($act.description)"
    let kws = ($act.keywords? | default [] | str join " ")
    $rows = ($rows | append { display: $disp, search: $"($disp) ($act.id) ($kws)" })
  }

  let picked_idx = (fuzzel-pick-searchable $rows $"($cat.label) › " 100 18)
  if ($picked_idx | is-empty) {
    return "cancel"
  }

  if $allow_back and $picked_idx == 0 {
    return "back"
  }

  let action_idx = if $allow_back { $picked_idx - 1 } else { $picked_idx }
  execute-action ($entries | get $action_idx) $host false
  "done"
}

def show-hierarchical-palette [categories: list<record>, prompt: string, host: string]: nothing -> nothing {
  if ($categories | is-empty) {
    notify "Onix Cockpit" $"No available categories on host ($host)" "low"
    return
  }

  loop {
    let search_row = $"󰍉  (pad-right 'Search All Actions...' 28) — Flat fuzzy search across all categories"
    let cat_rows = (
      $categories
      | each {|c|
          let title = (pad-right $"($c.icon)  ($c.label)" 28)
          let count = (pad-right $"\(($c.action_count)\)" 5)
          $"($title) ($count) — ($c.description)"
        }
    )

    let all_rows = ([$search_row] | append $cat_rows)
    let picked_idx = (fuzzel-pick $all_rows $prompt 104 14)
    if ($picked_idx | is-empty) {
      return
    }

    if $picked_idx == 0 {
      show-flat-palette $categories "search › " $host
      return
    }

    let cat = ($categories | get ($picked_idx - 1))
    if ($cat.actions | length) == 1 {
      execute-action ($cat.actions | first) $host false
      return
    }

    let outcome = (show-category-menu $cat $host true)
    if $outcome != "back" {
      return
    }
  }
}

# --- Public CLI commands ---

# Unified OnixOS Command Palette (hierarchical fuzzel menu, or --flat search)
def main [
  --flat (-f)        # Launch direct flat fuzzy search across all available actions
  --host: string     # Override detected hostname for capability filtering
] {
  let manifest = (load-manifest)
  let host = (resolve-hostname $host)
  let filtered = (filter-manifest $manifest $host false)
  let visible_ids = (flatten-actions $filtered | get id)
  let badges = (hardware-live-badges $visible_ids)
  let categories = (apply-live-badges $filtered $badges)
  let prompt = ($manifest.prompt? | default "onix › ")

  if $flat {
    show-flat-palette $categories $prompt $host
  } else {
    show-hierarchical-palette $categories $prompt $host
  }
}

# List available actions filtered by current host capabilities
def "main list" [
  --json (-j)              # Emit structured JSON with categories and filtered actions
  --all (-a)               # Include host/capability-gated actions that are unavailable here
  --live (-l)              # Probe live hardware/flow status badges and annotate action labels inline
  --category (-c): string  # Filter to a single category id
  --host: string           # Override detected hostname for capability filtering
] {
  let manifest = (load-manifest)
  let host = (resolve-hostname $host)
  mut categories = (filter-manifest $manifest $host $all)
  mut live_badges = {}

  if ($category | is-not-empty) {
    let target = ($category | str lowercase)
    $categories = ($categories | where {|c| ($c.id | str lowercase) == $target })
  }

  if $live {
    let visible_ids = (flatten-actions $categories | get id)
    $live_badges = (hardware-live-badges $visible_ids)
    $categories = (apply-live-badges $categories $live_badges)
  }

  let actions = (flatten-actions $categories)

  if $json {
    let base_payload = {
      schema: ($manifest.schema? | default "onix.cockpit.manifest.v1")
      version: ($manifest.version? | default 1)
      host: $host
      categories: $categories
      actions: $actions
    }
    let payload = if $live {
      $base_payload | merge { live_badges: $live_badges }
    } else {
      $base_payload
    }
    print ($payload | to json)
  } else {
    $actions | select category id label mode available description
  }
}

# Jump directly into one palette category by id (e.g. hardware, mantle, fleet)
def "main category" [
  id: string         # Category identifier from onix-cockpit.ncl
  --host: string     # Override detected hostname for capability filtering
] {
  let manifest = (load-manifest)
  let host = (resolve-hostname $host)
  let filtered = (filter-manifest $manifest $host false)
  let target = ($id | str lowercase)
  let matches = ($filtered | where {|c| ($c.id | str lowercase) == $target })

  if ($matches | is-empty) {
    let valid = ($manifest.categories | get id | str join ", ")
    error make { msg: $"Unknown or unavailable category '($id)' on host ($host). Known categories: ($valid)" }
  }

  let visible_ids = ($matches | first | get actions | get id)
  let badges = (hardware-live-badges $visible_ids)
  let cat = (apply-live-badges $matches $badges | first)
  if ($cat.actions | length) == 1 {
    execute-action ($cat.actions | first) $host false
  } else {
    show-category-menu $cat $host false | ignore
  }
}

# Execute a specific action directly by action id
def "main run" [
  action_id: string  # Action identifier from onix-cockpit.ncl
  --inline           # Execute terminal actions directly in the current terminal
  --force            # Bypass host/capability availability checks
  --host: string     # Override detected hostname for capability filtering
] {
  let manifest = (load-manifest)
  let host = (resolve-hostname $host)
  let categories = (filter-manifest $manifest $host true)
  let actions = (flatten-actions $categories)
  let matches = ($actions | where {|a| $a.id == $action_id })

  if ($matches | is-empty) {
    error make { msg: $"Unknown action id '($action_id)'. Run 'onix-menu list' to inspect valid ids." }
  }

  let action = ($matches | first)
  if (not $force) and (not $action.available) {
    error make {
      msg: $"Action '($action_id)' is unavailable on host '($host)' \(capability gate failed\). Pass --force to override."
    }
  }

  execute-action $action $host $inline $force
}

def find-store-binary [store_path: string, binary: string]: nothing -> string {
  if ($store_path | is-empty) or (not ($store_path | path exists)) {
    return ""
  }
  let expanded_root = (try { $store_path | path expand } catch { $store_path })
  if ($expanded_root | path type) == "file" {
    return $expanded_root
  }

  let bin_dir = ($store_path | path join "bin")
  if ($binary | is-not-empty) {
    let direct = ($bin_dir | path join $binary)
    if ($direct | path exists) {
      let resolved = (try { $direct | path expand } catch { $direct })
      if ($resolved | path type) == "file" {
        return $direct
      }
    }
  }

  if ($bin_dir | path exists) and (($bin_dir | path type) == "dir") {
    let entries = (try { ls $bin_dir | sort-by name } catch { [] })
    for entry in $entries {
      let resolved = (try { $entry.name | path expand } catch { $entry.name })
      if ($resolved | path type) == "file" {
        return $entry.name
      }
    }
  }

  ""
}

# Internal terminal runner for interactive Mantle package search actions
def "main mantle-exec" [
  op: string                # Operation: run, add, install, or verify (alias: sbom)
  attr: string              # Package attribute name (or package-request JSON path for install)
  store_path: string = ""   # Optional local store path from mantle search
  binary: string = ""       # Optional executable name under <store_path>/bin/
] {
  match $op {
    "run" => {
      if ($attr | str starts-with "-") {
        print -e $"Refusing flag-like package name for mantle try: ($attr)"
        hold-prompt 2
        exit 2
      }
      print $"=== Mantle Run: ($attr) ===\n"
      let code = (
        try {
          ^mantle try $attr
          0
        } catch {|err|
          print -e $"mantle try failed: ($err.msg)"
          1
        }
      )
      if $code != 0 {
        hold-prompt $code
      }
    }
    "add" => {
      if ($attr | str starts-with "-") {
        print -e $"Refusing flag-like package name for mantle add: ($attr)"
        hold-prompt 2
        exit 2
      }
      print $"=== Mantle DevShell Add: ($attr) ===\n"
      let has_manifest = ((($env.PWD | path join "mantle.ncl") | path exists) or (($env.PWD | path join "crunch.ncl") | path exists))
      if $has_manifest {
        let res = (^mantle add $attr | complete)
        if (($res.stdout | str trim) | is-not-empty) { print ($res.stdout | str trim) }
        if (($res.stderr | str trim) | is-not-empty) { print -e ($res.stderr | str trim) }
        hold-prompt $res.exit_code
      } else {
        print $"No mantle.ncl or crunch.ncl manifest found in ($env.PWD)."
        print $"To add '($attr)' to a project devShell, run in your project directory:"
        print $"  mantle add --init ($attr)"
        print $"Or enter an instant ephemeral shell without modifying files:"
        print $"  mantle try ($attr)"
        hold-prompt 0
      }
    }
    "install" => {
      print $"=== Mantle Profile Install: ($attr) ===\n"
      let profile_dir = (
        $env.ONIX_MANTLE_PROFILE?
        | default ($env.HOME | path join ".local" "state" "mantle" "profiles" "default")
        | path expand
      )
      let gen_res = (^mantle profile --profile $profile_dir generations --json | complete)
      mut expect_gen = "empty"
      if $gen_res.exit_code == 0 {
        let gen_data = (try { $gen_res.stdout | from json } catch { null })
        if $gen_data != null and ($gen_data.active? != null) {
          $expect_gen = ($gen_data.active | into string)
        }
      }

      if ($attr | path exists) and (($attr | path type) == "file") {
        let pkg_file = ($attr | path expand)
        let trusted_key = ($env.ONIX_MANTLE_TRUSTED_KEY? | default "" | str trim)
        if ($trusted_key | is-not-empty) {
          let res = (
            ^mantle profile --profile $profile_dir --expect-generation $expect_gen --trusted-public-key $trusted_key --apply install --package $pkg_file
            | complete
          )
          if (($res.stdout | str trim) | is-not-empty) { print ($res.stdout | str trim) }
          if (($res.stderr | str trim) | is-not-empty) { print -e ($res.stderr | str trim) }
          hold-prompt $res.exit_code
          if $res.exit_code != 0 { exit $res.exit_code }
        } else {
          print -e $"Profile target: ($profile_dir) \(active generation: ($expect_gen)\)"
          print -e "mantle profile install requires an explicit trusted PathInfo key (ONIX_MANTLE_TRUSTED_KEY / --trusted-public-key)."
          print -e $"Run: mantle profile --profile ($profile_dir) --expect-generation ($expect_gen) --trusted-public-key <name:base64> --apply install --package ($pkg_file)"
          hold-prompt 1
          exit 1
        }
      } else {
        print -e $"Profile target: ($profile_dir) \(active generation: ($expect_gen)\)"
        print -e $"mantle profile install --package expects an exact admitted package-request JSON file, not a bare attribute name \('($attr)'\)."
        print -e "Use one of:"
        print -e $"  mantle try ($attr)"
        print -e $"  mantle add ($attr)   # inside a project with mantle.ncl / crunch.ncl"
        print -e $"  mantle profile --profile ($profile_dir) --expect-generation ($expect_gen) --trusted-public-key <name:base64> --apply install --package <package-request.json>"
        hold-prompt 1
        exit 1
      }
    }
    "verify" | "sbom" => {
      print $"=== Mantle Store Info & Provenance Verification: ($attr) ===\n"
      mut code = 0
      if ($store_path | is-not-empty) and ($store_path | path exists) {
        let normalized_store_path = ($store_path | path expand --no-symlink)
        let store_dir = ($normalized_store_path | path dirname)
        let entry_name = ($normalized_store_path | path basename)
        if ($store_dir | is-empty) or ($entry_name | is-empty) {
          print -e $"Invalid store entry path: ($store_path)"
          hold-prompt 2
          exit 2
        }

        print $"Store path: ($store_path) \(store: ($store_dir), entry: ($entry_name)\)\n"
        print $"--- Store PathInfo \(mantle --store ($store_dir) store info ($entry_name)\) ---"
        let info = (^mantle --store $store_dir store info $entry_name | complete)
        if (($info.stdout | str trim) | is-not-empty) { print ($info.stdout | str trim) }
        if (($info.stderr | str trim) | is-not-empty) { print -e ($info.stderr | str trim) }
        if $info.exit_code != 0 {
          print -e $"Store PathInfo lookup failed \(exit ($info.exit_code)\) for '($entry_name)' in ($store_dir)."
          if $code == 0 { $code = $info.exit_code }
        }

        print $"\n--- Store Verification \(mantle --store ($store_dir) store verify ($entry_name)\) ---"
        let sver = (^mantle --store $store_dir store verify $entry_name | complete)
        if (($sver.stdout | str trim) | is-not-empty) { print ($sver.stdout | str trim) }
        if (($sver.stderr | str trim) | is-not-empty) { print -e ($sver.stderr | str trim) }
        let sver_combined = $"($sver.stdout)\n($sver.stderr)"
        if $sver.exit_code != 0 {
          print -e $"Store verification failed \(exit ($sver.exit_code)\) for '($entry_name)' in ($store_dir)."
          $code = $sver.exit_code
        } else if ($sver_combined =~ '(?m)(?:^|[^0-9])0\s+checked\b') {
          print -e $"Store verification checked 0 entries for '($entry_name)' in ($store_dir) \(no PathInfo verified\)."
          if $code == 0 { $code = 1 }
        }

        let bin_path = (find-store-binary $store_path $binary)
        if ($bin_path | is-not-empty) {
          print $"\n--- Binary Provenance \(mantle verify ($bin_path)\) ---"
          let ver = (^mantle verify $bin_path | complete)
          if (($ver.stdout | str trim) | is-not-empty) { print ($ver.stdout | str trim) }
          if (($ver.stderr | str trim) | is-not-empty) { print -e ($ver.stderr | str trim) }
          if $ver.exit_code != 0 and $code == 0 { $code = $ver.exit_code }
        } else {
          print $"\n--- Binary Provenance ---\n\(no executable binary found under ($store_path)/bin\)"
        }

        let pkg_lock = ($store_path | path join "Cargo.lock")
        if ($pkg_lock | path exists) and (($pkg_lock | path type) == "file") {
          print $"\n--- Package CycloneDX SBOM \(($pkg_lock)\) ---"
          let sb = (^mantle sbom --lock $pkg_lock --name $attr | complete)
          if (($sb.stdout | str trim) | is-not-empty) { print ($sb.stdout | str trim) }
          if (($sb.stderr | str trim) | is-not-empty) { print -e ($sb.stderr | str trim) }
          if $sb.exit_code != 0 { $code = $sb.exit_code }
        }
      } else {
        print $"Package '($attr)' is indexed \(not materialized locally yet\)."
        print $"Run `mantle try ($attr)` to materialize and run it ephemerally."
      }
      hold-prompt $code
      if $code != 0 { exit $code }
    }
    _ => {
      print -e $"Unknown mantle operation: ($op)"
      hold-prompt 2
      exit 2
    }
  }
}

# Internal terminal runner for onix-deploy dry-run / smoke actions
def "main deploy-exec" [
  mode: string   # dry-run or smoke
  host: string   # Target NixOS host name
] {
  if not ($host =~ '^[a-zA-Z0-9][a-zA-Z0-9._-]*$') {
    print -e $"Invalid deploy host name: ($host)"
    hold-prompt 2
    exit 2
  }
  let repo = ($env.HOME | path join "git" "onix-core")
  let base_args = if ($repo | path exists) {
    [$host, "--repo", $repo]
  } else {
    [$host]
  }
  let argv = if $mode == "dry-run" {
    ["onix-deploy"] | append $base_args | append ["--dry-run"]
  } else {
    ["onix-deploy"] | append $base_args | append ["--smoke-only"]
  }
  run-argv-inline $argv true
}

# Internal terminal runner for project devshell launches (holds on error instead of closing terminal)
def "main project-exec" [
  mode: string   # mantle-develop or mantle-shell-script
  dir: string    # Target repository or worktree directory
] {
  if not ($dir | path exists) {
    print -e $"Target directory not found: ($dir)"
    hold-prompt 2
    exit 2
  }
  cd $dir
  let code = match $mode {
    "mantle-develop" => {
      try {
        ^mantle develop
        0
      } catch {|err|
        print -e $"mantle develop failed: ($err.msg)"
        1
      }
    }
    "mantle-shell-script" => {
      let script = ($dir | path join "scripts" "mantle_shell.nu")
      if not ($script | path exists) {
        print -e $"Missing devshell script: ($script)"
        2
      } else {
        let env_shell = ($env.SHELL? | default "" | str trim)
        let sh_bin = if ($env_shell | is-not-empty) { $env_shell } else { "nu" }
        try {
          ^nu $script --exec $sh_bin
          0
        } catch {|err|
          print -e $"mantle_shell.nu failed: ($err.msg)"
          1
        }
      }
    }
    _ => {
      print -e $"Unknown project-exec mode: ($mode)"
      2
    }
  }
  if $code != 0 {
    hold-prompt $code
    exit $code
  }
}

# Internal terminal runner for interactive Mantle workflow check / run / project-checks
def "main workflow-exec" [
  op: string              # Operation: check, run, or project-checks
  repo: string            # Repository root path
  workflow: string = ""   # Workflow name or relative path
] {
  if not ($repo | path exists) {
    print -e $"Repository path not found: ($repo)"
    hold-prompt 2
    exit 2
  }
  cd $repo

  match $op {
    "check" => {
      if ($workflow | is-empty) or ($workflow | str starts-with "-") {
        print -e $"Invalid workflow name for check: ($workflow)"
        hold-prompt 2
        exit 2
      }
      run-argv-inline ["mantle", "workflow", "check", $workflow, "--json"] true
    }
    "run" => {
      if ($workflow | is-empty) or ($workflow | str starts-with "-") {
        print -e $"Invalid workflow name for run: ($workflow)"
        hold-prompt 2
        exit 2
      }
      run-argv-inline ["mantle", "workflow", "run", $workflow, "--allow-local-effects", "--progress", "text"] true
    }
    "project-checks" => {
      let checks_file = (repo-project-checks-file $repo)
      let argv = if ($checks_file | is-not-empty) and (($checks_file | path basename) != "mantle.ncl") {
        ["mantle", "workflow", "project-checks", "--file", $checks_file, "--json"]
      } else {
        ["mantle", "workflow", "project-checks", "--json"]
      }
      run-argv-inline $argv true
    }
    _ => {
      print -e $"Unknown workflow operation: ($op)"
      hold-prompt 2
      exit 2
    }
  }
}

# Internal terminal runner for live Fleet / Kiln / Lattice inspection actions
def "main fleet-exec" [
  op: string                     # Operation: inspect-claim, inspect-machine, lattice-show, lattice-query, herdr-machine, rex-host
  target: string = ""            # Claim ID, hostname, or Lattice run ID
  query_name: string = "status"  # Lattice query name for lattice-query (status, pending_signals, latest_heartbeat, full)
] {
  match $op {
    "inspect-claim" => {
      print $"=== Kiln Claim Details \(($target)\) ==="
      let res = (run-bounded "4" ["kiln-fleet", "claims"])
      if $res.exit_code == 0 {
        let parsed = (try { $res.stdout | from json } catch { null })
        if $parsed != null {
          let rows = if (($parsed | describe) | str starts-with "list") { $parsed } else { $parsed.claims? | default [] }
          let matching = ($rows | where {|c| (($c.id? | default ($c.claim_id? | default "") | into string) == $target) or ((claim-scope-summary $c) == $target) })
          if ($matching | is-not-empty) {
            print ($matching | to json)
          } else {
            print ($res.stdout | str trim)
          }
        } else {
          print ($res.stdout | str trim)
        }
      } else {
        print -e ($res.stderr | str trim)
      }
      hold-prompt $res.exit_code
    }
    "inspect-machine" => {
      print $"=== Fleet Machine Status: ($target) ==="
      let machines = (query-kiln-machines | where {|m| $m.target == $target })
      if ($machines | is-not-empty) {
        print ($machines | first | get data | to json)
      } else {
        let st = (run-bounded "3" ["kiln-fleet", "status", "--format", "json"])
        if $st.exit_code == 0 { print ($st.stdout | str trim) } else { print -e ($st.stderr | str trim) }
      }
      print "\n=== Kiln Rollout Status ==="
      let ro = (run-bounded "3" ["kiln-fleet", "rollout-status"])
      if $ro.exit_code == 0 and (($ro.stdout | str trim) | is-not-empty) {
        print ($ro.stdout | str trim)
      } else {
        print "(no active rollouts)"
      }
      hold-prompt 0
    }
    "lattice-show" => {
      if ($target | is-empty) or ($target | str starts-with "-") {
        print -e $"Invalid Lattice run ID: ($target)"
        hold-prompt 2
        exit 2
      }
      run-argv-inline ["lattice", "runs", "show", $target] true
    }
    "lattice-query" => {
      if ($target | is-empty) or ($target | str starts-with "-") {
        print -e $"Invalid Lattice run ID: ($target)"
        hold-prompt 2
        exit 2
      }
      let allowed_queries = ["status", "pending_signals", "latest_heartbeat", "full"]
      let q = if ($query_name in $allowed_queries) { $query_name } else {
        print -e $"Invalid Lattice query name '($query_name)' \(allowed: ($allowed_queries | str join ', ')\)"
        hold-prompt 2
        exit 2
      }
      run-argv-inline ["lattice", "runs", "query", $target, $q] true
    }
    "herdr-machine" => {
      if ($target | is-empty) or ($target | str starts-with "-") {
        print -e $"Invalid Herdr machine target: ($target)"
        hold-prompt 2
        exit 2
      }
      run-argv-inline ["herdr", "--machine", $target, "workspace", "list"] true
    }
    "rex-host" => {
      if ($target | is-empty) or ($target | str starts-with "-") {
        print -e $"Invalid Rex host target: ($target)"
        hold-prompt 2
        exit 2
      }
      run-argv-inline ["rex", "-S", $target, "session", "ls"] true
    }
    _ => {
      print -e $"Unknown fleet-exec operation: ($op)"
      hold-prompt 2
      exit 2
    }
  }
}
