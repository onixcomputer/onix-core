#!/usr/bin/env nu
# onix-keys: Dynamic searchable Niri keybind cheatsheet.
#
# Reads the exported JSON from `lib/niri-keybinds.ncl` (zero hardcoded bindings,
# zero drift) via `$env.ONIX_NIRI_KEYBINDS_JSON`, with fallback to Mantle/Nickel
# evaluation of the sibling `../lib/niri-keybinds.ncl` for standalone usage.
#
# Usage:
#   onix-keys                  Interactive searchable fuzzel cheatsheet
#   onix-keys --json           Structured JSON array of {category, chord, kind, summary}
#   onix-keys --table          Formatted Nushell table for terminal viewing
#   onix-keys --category <str> Filter by category name (case-insensitive substring)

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
    let base = ($binding.action | str replace -a "-" " " | str capitalize)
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
    }
  } else {
    {
      category: $category
      chord: $chord
      kind: "unknown"
      summary: (if ($comment | is-not-empty) { $comment } else { "(unspecified binding)" })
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

def show-fuzzel [entries: list<record>]: nothing -> nothing {
  if ($entries | is-empty) {
    if (which notify-send | is-not-empty) {
      ^notify-send -a "Keybinds" -u low "Keybinds" "No matching keybindings found"
    }
    return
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

  if (which wl-copy | is-not-empty) {
    $picked.chord | ^wl-copy
  }
  if (which notify-send | is-not-empty) {
    ^notify-send -a "Keybinds" -u low $"($picked.chord)" $"($picked.category): ($picked.summary)"
  }
}

# Dynamic searchable Niri keybind cheatsheet driven directly by niri-keybinds.ncl
def main [
  --json (-j)            # Output structured JSON array of {category, chord, kind, summary}
  --table (-t)           # Output a formatted Nushell table for terminal viewing
  --category (-c): string # Filter entries by category (case-insensitive substring)
] {
  let raw = (load-keybinds-raw)
  mut entries = (collect-bindings $raw)

  if ($category | is-not-empty) {
    let needle = ($category | str lowercase)
    $entries = ($entries | where {|e| ($e.category | str lowercase | str contains $needle) })
  }

  if $json {
    print ($entries | to json)
  } else if $table {
    $entries
  } else {
    show-fuzzel $entries
  }
}
