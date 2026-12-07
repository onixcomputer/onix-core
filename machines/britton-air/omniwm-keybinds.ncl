# OmniWM v0.9.0 keybindings for britton-air — projected from keymap.ncl.
#
# The same chords as aspen3's Niri (niri-keybinds.ncl), written in Niri's
# notation from the shared keymap and translated to OmniWM's KeySymbolMapper
# chord notation for ~/.config/omniwm/init.luau. Mod becomes Option: on a Mac
# keyboard Option sits where Super sits on a PC keyboard, and Cmd chords stay
# with macOS applications.
#
# Launch actions may carry @placeholder@ tokens that keymap-macos.nix resolves
# to macOS application bundles and store paths.
#
# Consumed by: keymap-macos.nix (renders ~/.config/omniwm/{settings,init}.luau)
# Validated at evaluation time.
let keymap = import "../../inventory/home-profiles/brittonr/base/keymap.ncl" in
let app_registry = import "../../inventory/home-profiles/brittonr/base/apps.ncl" in
let settings = import "../../inventory/home-profiles/brittonr/base/settings.ncl" in

let mod = keymap.modifiers.wm in
let nav = keymap.nav in
let wm = keymap.wm in

# --- Niri chord notation -> OmniWM KeySymbolMapper chord notation ---
# Lookups are case-insensitive. Single ASCII letters and digits pass through
# uppercased; every other key must be named here to match KeySymbolMapper.swift.
let modifier_names = {
  mod = "Option",
  alt = "Option",
  shift = "Shift",
  control = "Control",
  ctrl = "Control",
}
in

let key_names = {
  return = "Return",
  escape = "Escape",
  space = "Space",
  tab = "Tab",
  left = "Left Arrow",
  right = "Right Arrow",
  up = "Up Arrow",
  down = "Down Arrow",
  minus = "Minus",
  equal = "Equal",
  bracketleft = "Left Bracket",
  bracketright = "Right Bracket",
  slash = "Slash",
  period = "Period",
  comma = "Comma",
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
  let omni_key =
    if std.string.length key == 1 then
      std.string.uppercase key
    else
      lookup "key" key_names spec key
  in
  std.string.join "+" ((std.array.map (lookup "modifier" modifier_names spec) modifiers) @ [omni_key])
in

# --- OmniWM Luau action contract ---
let valid_cmd_heads = [
  "wm.cmd.closeFocusedWindow",
  "wm.cmd.consumeOrExpelWindowLeft",
  "wm.cmd.consumeOrExpelWindowRight",
  "wm.cmd.focus",
  "wm.cmd.focusMonitor",
  "wm.cmd.move",
  "wm.cmd.moveToMonitor",
  "wm.cmd.moveToWorkspace",
  "wm.cmd.resize",
  "wm.cmd.switchWorkspace",
  "wm.cmd.toggleColumnTabbed",
  "wm.cmd.toggleFullscreen",
  "wm.cmd.toggleOverview",
  "wm.cmd.toggleWorkspaceBar",
  "wm.act.launch",
]
in

let OmniAction =
  std.contract.from_validator (match {
    value if std.is_string value =>
      let head = std.array.first (std.string.split "(" value) in
      if std.array.elem head valid_cmd_heads then
        'Ok
      else
        'Error { message = "unknown OmniWM Luau action: \"%{value}\"" },
    _ => 'Error { message = "action must be a string" },
  }
  )
in

let Binding = {
  key | String,
  action | OmniAction,
}
in

let bind = fun spec omni_action => { key = chord spec, action = omni_action } in

# vim keys + arrow keys for one modifier prefix, in left/down/up/right order
let dir_binds = fun prefix left_act down_act up_act right_act =>
  [
    bind "%{prefix}+%{nav.left}" left_act,
    bind "%{prefix}+%{nav.down}" down_act,
    bind "%{prefix}+%{nav.up}" up_act,
    bind "%{prefix}+%{nav.right}" right_act,
    bind "%{prefix}+Left" left_act,
    bind "%{prefix}+Down" down_act,
    bind "%{prefix}+Up" up_act,
    bind "%{prefix}+Right" right_act,
  ]
in

# Niri's 10 numbered workspaces; key 0 is workspace 10.
let workspace_binds = fun prefix fn_name =>
  std.array.generate
    (fun i =>
      let n = i + 1 in
      let key_char = if n == 10 then "0" else std.to_string n in
      bind "%{prefix}+%{key_char}" "wm.cmd.%{fn_name}(%{std.to_string n})"
    )
    10
in

{
  apps = {
    terminal = app_registry.terminal.name,
    browser = app_registry.browser.name,
    sysmon = app_registry.sysmon.name,
  },

  resizeStepPercent = settings.layout.resizePercent,

  # Herdr's terminal prefix (secondary modifier + prefix key). Mod and the
  # secondary modifier both land on Option here, so no binding may take it.
  herdrPrefix = chord "%{keymap.modifiers.secondary}+%{keymap.herdr.prefixKey}",

  bindings | Array Binding =
    # --- Window management (Niri parity) ---
    [
      bind "%{mod}+%{wm.close}" "wm.cmd.closeFocusedWindow()",
      bind "%{mod}+%{wm.fullscreen}" "wm.cmd.toggleFullscreen()",
      bind "%{mod}+%{wm.toggleTabs}" "wm.cmd.toggleColumnTabbed()",
      bind "%{mod}+O" "wm.cmd.toggleOverview()",
    ]
    # --- Focus and move windows ---
    @ dir_binds mod "wm.cmd.focus(\"left\")" "wm.cmd.focus(\"down\")" "wm.cmd.focus(\"up\")" "wm.cmd.focus(\"right\")"
    @ dir_binds "%{mod}+Control" "wm.cmd.move(\"left\")" "wm.cmd.move(\"down\")" "wm.cmd.move(\"up\")" "wm.cmd.move(\"right\")"
    # --- Monitors ---
    @ [
      bind "%{mod}+Escape" "wm.cmd.focusMonitor(\"next\")",
      bind "%{mod}+Shift+%{nav.left}" "wm.cmd.focusMonitor(\"prev\")",
      bind "%{mod}+Shift+%{nav.right}" "wm.cmd.focusMonitor(\"next\")",
      bind "%{mod}+Shift+Left" "wm.cmd.focusMonitor(\"prev\")",
      bind "%{mod}+Shift+Right" "wm.cmd.focusMonitor(\"next\")",
    ]
    @ dir_binds
      "%{mod}+Control+Shift"
      "wm.cmd.moveToMonitor(\"left\")"
      "wm.cmd.moveToMonitor(\"down\")"
      "wm.cmd.moveToMonitor(\"up\")"
      "wm.cmd.moveToMonitor(\"right\")"
    # --- Niri column consume/expel ---
    @ [
      bind "%{mod}+BracketLeft" "wm.cmd.consumeOrExpelWindowLeft()",
      bind "%{mod}+BracketRight" "wm.cmd.consumeOrExpelWindowRight()",
    ]
    # --- Resizing ---
    @ [
      bind "%{mod}+Minus" "wm.cmd.resize(\"horizontal\", \"shrink\")",
      bind "%{mod}+Equal" "wm.cmd.resize(\"horizontal\", \"grow\")",
      bind "%{mod}+Shift+Minus" "wm.cmd.resize(\"vertical\", \"shrink\")",
      bind "%{mod}+Shift+Equal" "wm.cmd.resize(\"vertical\", \"grow\")",
    ]
    # --- Workspaces (1..10) ---
    @ workspace_binds mod "switchWorkspace"
    @ workspace_binds "%{mod}+Shift" "moveToWorkspace"
    # --- Application launchers ---
    @ [
      bind "%{mod}+%{wm.terminal}" "wm.act.launch({ \"/usr/bin/open\", \"-na\", \"@terminal@\" })",
      bind "%{mod}+%{wm.browser}" "wm.act.launch({ \"/bin/sh\", \"-c\", \"@browser@\" })",
      bind "%{mod}+%{wm.sysmon}" "wm.act.launch({ \"/usr/bin/open\", \"-na\", \"@terminal@\", \"--args\", \"@sysmon@\" })",
    ]
    # --- Cockpit: aspen3's Mod+Slash palette and Mod+Shift+F Flow Shield ---
    # r[impl onix.britton-air.cockpit-keys]
    @ [
      bind "%{mod}+Slash" "wm.act.launch({ \"@onix-jump@\" })",
      bind "%{mod}+Shift+F" "wm.act.launch({ \"@onix-flow@\", \"toggle\" })",
    ],
}
