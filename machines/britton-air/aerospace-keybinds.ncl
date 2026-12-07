# AeroSpace keybindings for britton-air — projected from keymap.ncl.
#
# The same chords as aspen3's Niri (niri-keybinds.ncl), written in Niri's
# notation from the shared keymap and translated to AeroSpace's. Mod becomes
# Option: on a Mac keyboard Option sits where Super sits on a PC keyboard,
# and Cmd chords stay with macOS applications.
#
# Commands may carry @placeholder@ tokens that keymap-macos.nix resolves to
# macOS application bundles and store paths.
#
# Consumed by: keymap-macos.nix (renders services.aerospace settings)
# Validated at evaluation time.
let keymap = import "../../inventory/home-profiles/brittonr/base/keymap.ncl" in
let app_registry = import "../../inventory/home-profiles/brittonr/base/apps.ncl" in
let settings = import "../../inventory/home-profiles/brittonr/base/settings.ncl" in

let mod = keymap.modifiers.wm in
let nav = keymap.nav in
let wm = keymap.wm in

# --- Niri chord notation -> AeroSpace chord notation ---
# Lookups are case-insensitive. Single letters and digits pass through
# lowercased; every other key must be named here.
let modifier_names = {
  mod = "alt",
  alt = "alt",
  shift = "shift",
  control = "ctrl",
  ctrl = "ctrl",
}
in

let key_names = {
  return = "enter",
  escape = "esc",
  space = "space",
  tab = "tab",
  left = "left",
  right = "right",
  up = "up",
  down = "down",
  minus = "minus",
  equal = "equal",
  bracketleft = "leftSquareBracket",
  bracketright = "rightSquareBracket",
  slash = "slash",
  period = "period",
  comma = "comma",
}
in

let lookup = fun kind table spec token =>
  let name = std.string.lowercase token in
  if std.record.has_field name table then
    std.record.get name table
  else
    std.fail_with "unknown %{kind} \"%{token}\" in \"%{spec}\""
in

let chord = fun spec =>
  let tokens = std.string.split "+" spec in
  let count = std.array.length tokens in
  let modifiers = std.array.slice 0 (count - 1) tokens in
  let key = std.array.last tokens in
  let aero_key =
    if std.string.length key == 1 then
      std.string.lowercase key
    else
      lookup "key" key_names spec key
  in
  std.string.join "-" ((std.array.map (lookup "modifier" modifier_names spec) modifiers) @ [aero_key])
in

# --- AeroSpace command registry ---
let valid_commands = [
  "close",
  "exec-and-forget",
  "focus",
  "focus-monitor",
  "fullscreen",
  "join-with",
  "layout",
  "move",
  "move-node-to-monitor",
  "move-node-to-workspace",
  "reload-config",
  "resize",
  "workspace",
]
in

let AeroCommand =
  std.contract.from_validator (match {
    value if std.is_string value =>
      let verb = std.array.first (std.string.split " " value) in
      if std.array.elem verb valid_commands then
        'Ok
      else
        'Error { message = "unknown aerospace command: \"%{value}\"" },
    _ => 'Error { message = "command must be a string" },
  }
  )
in

let Binding = {
  key | String,
  command | AeroCommand,
}
in

let bind = fun spec aero_command => { key = chord spec, command = aero_command } in

# vim keys + arrow keys for one modifier prefix, in left/down/up/right order
let dir_binds = fun prefix left_cmd down_cmd up_cmd right_cmd =>
  [
    bind "%{prefix}+%{nav.left}" left_cmd,
    bind "%{prefix}+%{nav.down}" down_cmd,
    bind "%{prefix}+%{nav.up}" up_cmd,
    bind "%{prefix}+%{nav.right}" right_cmd,
    bind "%{prefix}+Left" left_cmd,
    bind "%{prefix}+Down" down_cmd,
    bind "%{prefix}+Up" up_cmd,
    bind "%{prefix}+Right" right_cmd,
  ]
in

# Niri's 10 numbered workspaces; key 0 is workspace 10.
let workspace_binds = fun prefix command =>
  std.array.generate
    (fun i =>
      let n = i + 1 in
      let key_char = if n == 10 then "0" else std.to_string n in
      bind "%{prefix}+%{key_char}" "%{command} %{std.to_string n}"
    )
    10
in

# AeroSpace resizes by pixels; scale Niri's percentage step by a 1440 px
# reference width (the laptop panel's default scaled width).
let resize_step = std.to_string (settings.layout.resizePercent * 1440 / 100) in

{
  apps = {
    terminal = app_registry.terminal.name,
    browser = app_registry.browser.name,
    sysmon = app_registry.sysmon.name,
  },

  # Herdr's terminal prefix (secondary modifier + prefix key). Mod and the
  # secondary modifier both land on Option here, so no binding may take it.
  herdrPrefix = chord "%{keymap.modifiers.secondary}+%{keymap.herdr.prefixKey}",

  bindings | Array Binding =
    # --- Window management ---
    [
      bind "%{mod}+%{wm.close}" "close",
      bind "%{mod}+%{wm.fullscreen}" "fullscreen",
      bind "%{mod}+%{wm.toggleTabs}" "layout tiles accordion",
      bind "%{mod}+%{wm.reload}" "reload-config",
    ]
    # --- Focus and move windows ---
    @ dir_binds mod "focus left" "focus down" "focus up" "focus right"
    @ dir_binds "%{mod}+Control" "move left" "move down" "move up" "move right"
    # --- Monitors ---
    @ [bind "%{mod}+Escape" "focus-monitor --wrap-around next"]
    @ dir_binds "%{mod}+Shift" "focus-monitor left" "focus-monitor down" "focus-monitor up" "focus-monitor right"
    @ dir_binds
      "%{mod}+Control+Shift"
      "move-node-to-monitor left"
      "move-node-to-monitor down"
      "move-node-to-monitor up"
      "move-node-to-monitor right"
    # --- Column operations (consume-or-expel) ---
    @ [
      bind "%{mod}+BracketLeft" "join-with left",
      bind "%{mod}+BracketRight" "join-with right",
    ]
    # --- Resizing ---
    @ [
      bind "%{mod}+Minus" "resize width -%{resize_step}",
      bind "%{mod}+Equal" "resize width +%{resize_step}",
      bind "%{mod}+Shift+Minus" "resize height -%{resize_step}",
      bind "%{mod}+Shift+Equal" "resize height +%{resize_step}",
    ]
    # --- Workspaces ---
    @ workspace_binds mod "workspace"
    @ workspace_binds "%{mod}+Shift" "move-node-to-workspace"
    # --- Application launchers ---
    @ [
      bind "%{mod}+%{wm.terminal}" "exec-and-forget @terminal@",
      bind "%{mod}+%{wm.browser}" "exec-and-forget @browser@",
      bind "%{mod}+%{wm.sysmon}" "exec-and-forget @terminal@ --args @sysmon@",
    ]
    # --- Cockpit: aspen3's Mod+Slash palette and Mod+Shift+F Flow Shield ---
    # r[impl onix.britton-air.cockpit-keys]
    @ [
      bind "%{mod}+Slash" "exec-and-forget @onix-jump@",
      bind "%{mod}+Shift+F" "exec-and-forget @onix-flow@ toggle",
    ],
}
