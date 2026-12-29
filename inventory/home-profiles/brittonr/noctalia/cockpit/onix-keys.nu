#!/usr/bin/env nu
# onix-keys: Dynamic searchable Niri keybind cheatsheet.
#
# Reads the exported JSON from `lib/niri-keybinds.ncl` (zero hardcoded bindings,
# zero drift) via `$env.ONIX_NIRI_KEYBINDS_JSON`, with fallback to Mantle/Nickel
# evaluation of the sibling `../lib/niri-keybinds.ncl` for standalone usage.
#
# Usage:
#   onix-keys                      Interactive searchable fuzzel cheatsheet (Run now / Copy chord)
#   onix-keys --run                Interactive fuzzel picker that executes the selected binding immediately
#   onix-keys --copy               Interactive fuzzel picker that copies the selected chord only
#   onix-keys --execute <chord> [--dry-run]
#                                  Execute (or dry-run resolve argv for) a specific keybind chord
#   onix-keys --json               Structured JSON array of {category, chord, kind, summary}
#   onix-keys --table              Formatted Nushell table for terminal viewing
#   onix-keys --category <str>     Filter by category name (case-insensitive substring)

const SELF_DIR = (path self | path dirname)

const GROUP_ORDER = [
  "windowManagement",
  "windowManagementSpawn",
  "focusNav",
  "moveNav",
  "monitorNav",
  "monitorMove",
  "columns",
  "resize",
  "workspaceFocus",
  "workspaceMove",
  "applications",
  "noctalia",
  "media",
  "capture",
  "captureActions",
  "cockpit",
  "rex",
  "continuity",
  "dictation",
]

def load-keybinds-raw [] {
  let env_path = ($env.ONIX_NIRI_KEYBINDS_JSON? | default "" | str trim)
  if ($env_path | is-not-empty) {
    if not ($env_path | path exists) {
      error make { msg: $"ONIX_NIRI_KEYBINDS_JSON file not found: ($env_path)" }
    }
    return (open --raw $env_path | from json)
  }

  let xdg_cfg = ($env.XDG_CONFIG_HOME? | default ($env.HOME | path join ".config"))
  let json_fallbacks = [
    ($xdg_cfg | path join "onix" "niri-keybinds.json")
    "/etc/onix/niri-keybinds.json"
  ]
  for candidate in $json_fallbacks {
    if ($candidate | path exists) {
      return (open --raw $candidate | from json)
    }
  }

  let ncl_path = ($SELF_DIR | path join ".." "lib" "niri-keybinds.ncl" | path expand)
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
    msg: "Could not locate keybinds JSON. Set ONIX_NIRI_KEYBINDS_JSON or install mantle/nickel."
  }
}

def group-label [group: string]: nothing -> string {
  match $group {
    "windowManagement" | "windowManagementSpawn" => "Window Management"
    "focusNav" => "Focus Navigation"
    "moveNav" => "Move Windows"
    "monitorNav" => "Monitor Focus"
    "monitorMove" => "Move to Monitor"
    "columns" => "Columns"
    "resize" => "Resize"
    "workspaceFocus" => "Workspace Focus"
    "workspaceMove" => "Workspace Move"
    "applications" => "Applications"
    "noctalia" => "Noctalia"
    "media" => "Media & Hardware"
    "capture" | "captureActions" => "Capture"
    "cockpit" => "Cockpit"
    "rex" => "Rex Fleet"
    "continuity" => "Continuity"
    "dictation" => "Dictation"
    _ => (
      $group
      | str replace -ra '([a-z0-9])([A-Z])' '$1 $2'
      | str replace -a '_' ' '
      | str replace -a '-' ' '
      | str title-case
    )
  }
}

def expand-placeholders [text: string]: nothing -> string {
  let terminal = ($env.ONIX_KEYBIND_TERMINAL? | default "kitty")
  let browser = ($env.ONIX_KEYBIND_BROWSER? | default "librewolf")
  let file_manager = ($env.ONIX_KEYBIND_FILE_MANAGER? | default "yazi")
  let sysmon = ($env.ONIX_KEYBIND_SYSMON? | default "btop")
  let brightness = ($env.ONIX_KEYBIND_BRIGHTNESS_TARGET? | default "display")

  $text
  | str replace -a "@terminal@" $terminal
  | str replace -a "@browser@" $browser
  | str replace -a "@fileManager@" $file_manager
  | str replace -a "@sysmon@" $sysmon
  | str replace -a "@xcwd@" "xcwd"
  | str replace -a "@noctalia-shell@" "noctalia"
  | str replace -a "@brightness-target@" $brightness
  | str replace -a "@earwig@" "earwig"
  | str replace -ra '@([A-Za-z0-9_-]+)@' '$1'
}

def humanize-noctalia [argv: list<string>]: nothing -> string {
  let sub = ($argv | get -o 2 | default "")
  let extra = ($argv | skip 3 | str join " ")
  match $sub {
    "panel-toggle" => $"Noctalia: Toggle ($extra) panel"
    "theme-mode-toggle" => "Noctalia: Toggle dark/light theme mode"
    "notification-clear-active" => "Noctalia: Clear active notifications"
    "notification-clear-history" => "Noctalia: Clear notification history"
    "session" => $"Noctalia: Session ($extra)"
    "volume-up" => "Noctalia: Volume up"
    "volume-down" => "Noctalia: Volume down"
    "volume-mute" => "Noctalia: Toggle audio mute"
    "mic-mute" => "Noctalia: Toggle microphone mute"
    "brightness-up" => $"Noctalia: Brightness up \(($extra)\)"
    "brightness-down" => $"Noctalia: Brightness down \(($extra)\)"
    _ => {
      let clean = ($sub | str replace -a "-" " ")
      if ($extra | is-not-empty) {
        $"Noctalia: ($clean) ($extra)"
      } else {
        $"Noctalia: ($clean)"
      }
    }
  }
}

def humanize-spawn [raw_argv: list<string>]: nothing -> string {
  let terminal = ($env.ONIX_KEYBIND_TERMINAL? | default "kitty")
  let browser = ($env.ONIX_KEYBIND_BROWSER? | default "librewolf")
  let file_manager = ($env.ONIX_KEYBIND_FILE_MANAGER? | default "yazi")
  let sysmon = ($env.ONIX_KEYBIND_SYSMON? | default "btop")

  let argv = ($raw_argv | each {|tok| expand-placeholders $tok })
  let head = ($argv | get -o 0 | default "")
  let second = ($argv | get -o 1 | default "")
  let third = ($argv | get -o 2 | default "")

  if $head == "noctalia" and $second == "msg" {
    humanize-noctalia $argv
  } else if $head == "sh" and $second == "-c" and ($third | is-not-empty) {
    if ($third | str contains "xcwd") and ($third | str contains $file_manager) {
      $"Open file manager \(($file_manager)\) in current directory"
    } else if ($third | str contains "xcwd") {
      $"Launch terminal \(($terminal)\) in current directory"
    } else {
      $third
    }
  } else if $head == "earwig" {
    $"Earwig dictation: ($argv | skip 1 | str join ' ')"
  } else if $head == "playerctl" {
    $"Media: ($argv | skip 1 | str join ' ' | str replace -a '-' ' ')"
  } else if ($argv | length) == 1 and $head == $terminal {
    $"Launch terminal \(($terminal)\)"
  } else if ($argv | length) == 1 and $head == $browser {
    $"Launch browser \(($browser)\)"
  } else if ($argv | length) == 2 and $head == $terminal and $second == $sysmon {
    $"Open system monitor \(($sysmon)\)"
  } else if $head == "niri" and $second == "msg" and $third == "action" {
    let act = ($argv | skip 3 | str join " " | str replace -a "-" " " | str capitalize)
    $"Niri: ($act)"
  } else {
    $argv | str join " "
  }
}

def normalize-binding [category: string, binding: record]: nothing -> record {
  let chord = ($binding.key? | default "" | str trim)
  let comment = ($binding.comment? | default "" | str trim)
  let cols = ($binding | columns)

  if ("action" in $cols) {
    let action_name = ($binding.action | str trim)
    let base = ($action_name | str replace -a "-" " " | str capitalize)
    let args = ($binding.args? | default "" | str trim)
    let action_text = if ($args | is-not-empty) { $"($base) ($args)" } else { $base }
    let summary = if ($comment | is-not-empty) {
      $"($comment) \(($action_text)\)"
    } else {
      $action_text
    }
    {
      category: $category
      chord: $chord
      kind: "action"
      summary: $summary
      action_name: $action_name
      action_args: $args
      spawn_argv: []
      raw_kdl: ""
    }
  } else if ("spawn" in $cols) {
    let expanded = ($binding.spawn | each {|tok| expand-placeholders $tok })
    let readable = (humanize-spawn $binding.spawn)
    let cmd_str = ($expanded | str join " ")
    let summary = if ($comment | is-not-empty) {
      $"($comment) [($cmd_str)]"
    } else {
      $readable
    }
    {
      category: $category
      chord: $chord
      kind: "spawn"
      summary: $summary
      action_name: ""
      action_args: ""
      spawn_argv: $expanded
      raw_kdl: ""
    }
  } else if ("raw" in $cols) {
    let clean = (
      expand-placeholders $binding.raw
      | str replace -a "%%" "%"
      | str replace -a '"' ""
      | str trim
    )
    let parts = ($clean | split row " ")
    let verb = ($parts | get -o 0 | default "" | str replace -a "-" " " | str capitalize)
    let rest = ($parts | skip 1 | str join " ")
    let raw_text = if ($rest | is-not-empty) { $"($verb) ($rest)" } else { $verb }
    let summary = if ($comment | is-not-empty) {
      $"($comment) \(($raw_text)\)"
    } else {
      $raw_text
    }
    {
      category: $category
      chord: $chord
      kind: "raw"
      summary: $summary
      action_name: ""
      action_args: ""
      spawn_argv: []
      raw_kdl: $clean
    }
  } else {
    {
      category: $category
      chord: $chord
      kind: "unknown"
      summary: (if ($comment | is-not-empty) { $comment } else { "(unspecified binding)" })
      action_name: ""
      action_args: ""
      spawn_argv: []
      raw_kdl: ""
    }
  }
}

def public-entries [entries: list<record>]: nothing -> list<record> {
  $entries | each {|e|
    {
      category: $e.category
      chord: $e.chord
      kind: $e.kind
      summary: $e.summary
    }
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

def copy-chord-and-notify [entry: record, extra_note: string = ""]: nothing -> nothing {
  if (has-bin "wl-copy") {
    try { $entry.chord | ^wl-copy o> /dev/null e> /dev/null }
  }
  if (has-bin "notify-send") {
    let body = if ($extra_note | is-not-empty) {
      $"($entry.category): ($entry.summary) — ($extra_note)"
    } else {
      $"($entry.category): ($entry.summary)"
    }
    ^notify-send -a "Keybinds" -u low $"($entry.chord)" $body
  }
}

def run-niri-bounded [niri_exe: string, args: list<string>]: nothing -> record {
  if (has-bin "timeout") {
    ^timeout 1 $niri_exe ...$args | complete
  } else {
    ^$niri_exe ...$args | complete
  }
}

def spawn-detached [argv: list<string>]: nothing -> nothing {
  if ($argv | is-empty) {
    return
  }

  if (($env.NIRI_SOCKET? | default "") | is-not-empty) and (has-bin "niri") {
    let niri_exe = (resolve-external-bin "niri")
    let res = (run-niri-bounded $niri_exe (["msg", "action", "spawn", "--"] | append $argv))
    if $res.exit_code == 0 {
      return
    }
  }

  if (($env.DBUS_SESSION_BUS_ADDRESS? | default "") | is-not-empty) and (has-bin "systemd-run") {
    let res = (^systemd-run --user --quiet --collect -- ...$argv | complete)
    if $res.exit_code == 0 {
      return
    }
  }

  if (has-bin "setsid") {
    try {
      ^setsid -f ...$argv o> /dev/null e> /dev/null
    }
    return
  }

  let cmd = ($argv | first)
  let args = ($argv | skip 1)
  ^$cmd ...$args
}

const ALLOWLISTED_RAW_NIRI_ACTIONS = [
  "set-column-width",
  "set-window-height",
]

def tokenize-kdl-args [raw_text: string]: nothing -> list<string> {
  let text = ($raw_text | str replace -a "%%" "%" | str trim)
  if ($text | is-empty) {
    return []
  }
  mut tokens = []
  mut cur = ""
  mut in_quotes = false
  mut escaped = false
  mut has_token = false

  for ch in ($text | split chars) {
    if $escaped {
      $cur = $"($cur)($ch)"
      $escaped = false
      $has_token = true
      continue
    }
    if $in_quotes {
      if $ch == "\\" {
        $escaped = true
      } else if $ch == '"' {
        $in_quotes = false
      } else {
        $cur = $"($cur)($ch)"
      }
      $has_token = true
      continue
    }
    if $ch == '"' {
      $in_quotes = true
      $has_token = true
    } else if ($ch =~ '^\s$') {
      if $has_token {
        $tokens = ($tokens | append $cur)
        $cur = ""
        $has_token = false
      }
    } else {
      $cur = $"($cur)($ch)"
      $has_token = true
    }
  }
  if $has_token {
    $tokens = ($tokens | append $cur)
  }
  $tokens
}

def build-niri-action-plan [entry: record, action_tokens: list<string>, arg_tokens: list<string>]: nothing -> record {
  let needs_sep = ($arg_tokens | any {|tok| $tok | str starts-with "-" })
  let argv = if $needs_sep {
    ["niri", "msg", "action"] | append $action_tokens | append ["--"] | append $arg_tokens
  } else {
    ["niri", "msg", "action"] | append $action_tokens | append $arg_tokens
  }
  let niri_bin = (resolve-external-bin "niri")
  {
    chord: $entry.chord
    category: $entry.category
    kind: $entry.kind
    summary: $entry.summary
    mode: "niri-action"
    executable: (if ($niri_bin | is-not-empty) { $niri_bin } else { "niri" })
    executable_found: ($niri_bin | is-not-empty)
    argv: $argv
    reason: ""
  }
}

def plan-binding-execution [entry: record]: nothing -> record {
  match $entry.kind {
    "action" => {
      let action_tokens = (tokenize-kdl-args $entry.action_name)
      let arg_tokens = (tokenize-kdl-args $entry.action_args)
      build-niri-action-plan $entry $action_tokens $arg_tokens
    }
    "spawn" => {
      let raw_argv = ($entry.spawn_argv? | default [])
      if ($raw_argv | is-empty) {
        return {
          chord: $entry.chord
          category: $entry.category
          kind: "spawn"
          summary: $entry.summary
          mode: "copy-fallback"
          executable: ""
          executable_found: false
          argv: []
          reason: "empty spawn command; copied chord instead"
        }
      }

      let raw_head = ($raw_argv | first)
      let raw_second = ($raw_argv | get -o 1 | default "")
      let head_base = ($raw_head | path basename)
      if ($head_base in ["sh", "bash"]) and ($raw_second == "-c") {
        return {
          chord: $entry.chord
          category: $entry.category
          kind: "spawn"
          summary: $entry.summary
          mode: "copy-fallback"
          executable: ""
          executable_found: false
          argv: []
          reason: "shell-wrapped binding falls back to copy (no sh -c execution)"
        }
      }

      let adapted = if ($head_base == "rio") and (($raw_argv | length) > 1) and (not ($raw_second in ["-e", "--command", "--working-dir"])) {
        [$raw_head, "-e"] | append ($raw_argv | skip 1)
      } else {
        $raw_argv
      }

      let cmd = ($adapted | first)
      let rest = ($adapted | skip 1)
      let resolved_pair = if ($cmd | str contains "/") {
        { path: $cmd, found: ($cmd | path exists) }
      } else {
        let found_bin = (resolve-external-bin $cmd)
        if ($found_bin | is-not-empty) {
          { path: $found_bin, found: true }
        } else {
          { path: $cmd, found: false }
        }
      }

      {
        chord: $entry.chord
        category: $entry.category
        kind: "spawn"
        summary: $entry.summary
        mode: "spawn"
        executable: $resolved_pair.path
        executable_found: $resolved_pair.found
        argv: ([$resolved_pair.path] | append $rest)
        reason: ""
      }
    }
    "raw" => {
      let raw_text = ($entry.raw_kdl? | default "" | str trim)
      let safe_single = (
        ($raw_text | is-not-empty)
        and (not ($raw_text | str contains ";"))
        and (not ($raw_text | str contains "{"))
        and (not ($raw_text | str contains "}"))
      )
      if $safe_single {
        let tokens = (tokenize-kdl-args $raw_text)
        let head = ($tokens | get -o 0 | default "")
        if ($head in $ALLOWLISTED_RAW_NIRI_ACTIONS) {
          return (build-niri-action-plan $entry [$head] ($tokens | skip 1))
        }
      }
      {
        chord: $entry.chord
        category: $entry.category
        kind: $entry.kind
        summary: $entry.summary
        mode: "copy-fallback"
        executable: ""
        executable_found: false
        argv: []
        reason: "raw KDL binding falls back to copying chord (no shell execution)"
      }
    }
    _ => {
      {
        chord: $entry.chord
        category: $entry.category
        kind: $entry.kind
        summary: $entry.summary
        mode: "copy-fallback"
        executable: ""
        executable_found: false
        argv: []
        reason: "raw KDL binding falls back to copying chord (no shell execution)"
      }
    }
  }
}

def execute-binding [entry: record, dry_run: bool = false]: nothing -> nothing {
  let plan = (plan-binding-execution $entry)
  if $dry_run {
    print ($plan | merge { dry_run: true } | to json)
    return
  }

  match $plan.mode {
    "niri-action" => {
      if not $plan.executable_found {
        copy-chord-and-notify $entry "niri not found in PATH; copied chord instead"
        return
      }
      let action_args = ($plan.argv | skip 1)
      let res = (run-niri-bounded $plan.executable $action_args)
      if $res.exit_code != 0 {
        let err = ($res.stderr | str trim)
        let note = if ($err | is-not-empty) { $"niri action failed: ($err)" } else { "niri action failed" }
        copy-chord-and-notify $entry $note
      }
    }
    "spawn" => {
      if not $plan.executable_found {
        copy-chord-and-notify $entry $"executable '($plan.executable)' not found in PATH; copied chord instead"
        return
      }
      spawn-detached $plan.argv
    }
    _ => {
      let note = if ($plan.reason | is-not-empty) { $plan.reason } else { "copied chord" }
      copy-chord-and-notify $entry $note
    }
  }
}

def collect-bindings [raw: record]: nothing -> list<record> {
  let present_groups = ($raw | columns)
  let ordered_known = ($GROUP_ORDER | where {|g| $g in $present_groups })
  let extra_groups = ($present_groups | where {|g| not ($g in $GROUP_ORDER) } | sort)
  let all_groups = ($ordered_known | append $extra_groups)

  mut out = []
  for group in $all_groups {
    let label = (group-label $group)
    let items = ($raw | get $group)
    for binding in $items {
      $out = ($out | append (normalize-binding $label $binding))
    }
  }
  $out
}

def pad-right [text: string, width: int]: nothing -> string {
  $text | fill --alignment left --character " " --width $width
}

def fuzzel-pick-action [entry: record]: nothing -> string {
  let plan = (plan-binding-execution $entry)
  let run_label = if $plan.mode == "copy-fallback" {
    $"󰐊  Run now    — ($entry.summary) [falls back to copy]"
  } else {
    $"󰐊  Run now    — ($entry.summary)"
  }
  let choices = [
    $"1\t($run_label)"
    $"2\t󰆏  Copy chord — ($entry.chord)"
  ] | str join "\n"

  let res = (
    $choices
    | ^fuzzel --dmenu --only-match --prompt $"($entry.chord) › " --with-nth=2 --match-nth=2 --accept-nth=1 --width 90 --lines 2 --minimal-lines
    | complete
  )
  if $res.exit_code != 0 {
    return "cancel"
  }
  let raw_idx = ($res.stdout | str trim)
  if ($raw_idx | is-empty) {
    return "cancel"
  }
  let idx = (try { ($raw_idx | into int) - 1 } catch { -1 })
  match $idx {
    0 => "run"
    1 => "copy"
    _ => "cancel"
  }
}

def show-fuzzel [entries: list<record>, direct_run: bool, copy_only: bool]: nothing -> nothing {
  if ($entries | is-empty) {
    if (has-bin "notify-send") {
      ^notify-send -a "Keybinds" -u low "Keybinds" "No matching keybindings found"
    }
    return
  }
  if not (has-bin "fuzzel") {
    error make { msg: "fuzzel not found in PATH; use --json, --table, or --execute <chord>" }
  }

  let rows = (
    $entries
    | enumerate
    | each {|row|
        let idx = ($row.index + 1)
        let e = $row.item
        let cat = (pad-right $"[($e.category)]" 20)
        let chord = (pad-right $e.chord 25)
        $"($idx)\t($cat) ($chord) ($e.summary)"
      }
    | str join "\n"
  )

  let res = (
    $rows
    | ^fuzzel --dmenu --only-match --prompt "keys › " --with-nth=2 --match-nth=2 --accept-nth=1 --width 110 --lines 22
    | complete
  )

  if $res.exit_code != 0 {
    return
  }

  let selected_idx = ($res.stdout | str trim)
  if ($selected_idx | is-empty) {
    return
  }

  let pos = (try { ($selected_idx | into int) - 1 } catch { -1 })
  if $pos < 0 or $pos >= ($entries | length) {
    return
  }
  let picked = ($entries | get -o $pos)
  if ($picked | is-empty) {
    return
  }

  if $copy_only {
    copy-chord-and-notify $picked
    return
  }
  if $direct_run {
    execute-binding $picked false
    return
  }

  match (fuzzel-pick-action $picked) {
    "run" => { execute-binding $picked false }
    "copy" => { copy-chord-and-notify $picked }
    _ => { }
  }
}

def find-binding-by-chord [entries: list<record>, chord: string] {
  let target = ($chord | str trim)
  let exact = ($entries | where {|e| $e.chord == $target })
  if ($exact | is-not-empty) {
    return ($exact | first)
  }
  let needle = ($target | str lowercase)
  let ci = ($entries | where {|e| ($e.chord | str lowercase) == $needle })
  if ($ci | is-not-empty) {
    return ($ci | first)
  }
  null
}

# Dynamic searchable & actionable Niri keybind cheatsheet driven directly by niri-keybinds.ncl
def main [
  --json (-j)              # Output structured JSON array of {category, chord, kind, summary}
  --table (-t)             # Output a formatted Nushell table for terminal viewing
  --category (-c): string  # Filter entries by category (case-insensitive substring)
  --run (-r)               # In interactive fuzzel mode, execute selected binding directly
  --copy                   # In interactive fuzzel mode, copy selected chord without action menu
  --execute (-e): string   # Execute a specific binding by chord (exact or case-insensitive match)
  --dry-run                # Emit resolved execution plan JSON for --execute without executing
] {
  let raw = (load-keybinds-raw)
  mut entries = (collect-bindings $raw)

  if ($category | is-not-empty) {
    let needle = ($category | str lowercase)
    $entries = ($entries | where {|e| ($e.category | str lowercase | str contains $needle) })
  }

  if ($execute | is-not-empty) {
    let matched = (find-binding-by-chord $entries $execute)
    if $matched == null {
      error make { msg: $"Unknown keybind chord '($execute)'. Run 'onix-keys --json' to list valid chords." }
    }
    execute-binding $matched $dry_run
    return
  }

  if $json {
    print ((public-entries $entries) | to json)
  } else if $table {
    public-entries $entries
  } else {
    show-fuzzel $entries $run $copy
  }
}
