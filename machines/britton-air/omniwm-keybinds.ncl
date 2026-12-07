# OmniWM v0.9.0 keybindings and shared Niri settings for britton-air —
# projected from keymap.ncl, settings.ncl, input.ncl, and apps.ncl.
#
# Matches aspen3's Niri (niri.nix + niri-keybinds.ncl) as closely as macOS
# allows: Mod becomes Option (where Super sits on PC keyboards), Cmd stays
# with macOS apps, vim J/K cross workspaces at column edges while arrow Up/Down
# stay within the column, Option+M maximizes column, Option+P cycles preset
# widths (1/3, 1/2, 2/3), Option+Tab toggles Overview, Option+[/] consume/expel,
# Option+W toggles tabbed column, Option+V opens clipboard history, Option+D
# opens Decision Deck, Option+/ opens Jump, and Option+Shift+F toggles Flow.
#
# Consumed by: keymap-macos.nix (renders ~/.config/omniwm/{settings,init}.luau)
# Validated at evaluation time.
let keymap = import "../../inventory/home-profiles/brittonr/base/keymap.ncl" in
let app_registry = import "../../inventory/home-profiles/brittonr/base/apps.ncl" in
let settings = import "../../inventory/home-profiles/brittonr/base/settings.ncl" in
let input = import "../../inventory/home-profiles/brittonr/base/input.ncl" in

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
  "wm.cmd.cycleSize",
  "wm.cmd.focus",
  "wm.cmd.focusMonitor",
  "wm.cmd.focusWindowOrWorkspaceDown",
  "wm.cmd.focusWindowOrWorkspaceUp",
  "wm.cmd.moveColumn",
  "wm.cmd.moveColumnToWorkspace",
  "wm.cmd.moveToMonitor",
  "wm.cmd.moveWindowDown",
  "wm.cmd.moveWindowDownOrToWorkspaceDown",
  "wm.cmd.moveWindowUp",
  "wm.cmd.moveWindowUpOrToWorkspaceUp",
  "wm.cmd.openCommandPalette",
  "wm.cmd.setContainerPrimarySpan",
  "wm.cmd.setWindowSecondarySpan",
  "wm.cmd.switchWorkspace",
  "wm.cmd.toggleColumnTabbed",
  "wm.cmd.toggleContainerFullPrimarySpan",
  "wm.cmd.toggleFocusedWindowFloating",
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

  layout = {
    gaps = settings.layout.gaps,
    borderWidth = settings.layout.borderWidth,
    presetColumnWidths = settings.layout.presetColumnWidths,
    resizeStepPercent = settings.layout.resizePercent,
  },

  mouse = {
    focusFollows = input.mouse.focusFollows,
    warpToFocus = input.mouse.warpToFocus,
  },

  # Herdr's terminal prefix (secondary modifier + prefix key). Mod and the
  # secondary modifier both land on Option here, so no binding may take it.
  herdrPrefix = chord "%{keymap.modifiers.secondary}+%{keymap.herdr.prefixKey}",

  bindings | Array Binding =
    # --- Window management (1:1 Niri parity) ---
    [
      bind "%{mod}+Shift+Slash" "wm.cmd.openCommandPalette(\"commands\")",
      bind "%{mod}+%{wm.close}" "wm.cmd.closeFocusedWindow()",
      bind "%{mod}+%{wm.toggleTabs}" "wm.cmd.toggleColumnTabbed()",
      bind "%{mod}+%{wm.fullscreen}" "wm.cmd.toggleFullscreen()",
      bind "%{mod}+%{wm.maxColumn}" "wm.cmd.toggleContainerFullPrimarySpan()",
      bind "%{mod}+%{wm.presetWidth}" "wm.cmd.cycleSize(\"forward\")",
      bind "%{mod}+%{wm.overview}" "wm.cmd.toggleOverview()",
      bind "%{mod}+Shift+Space" "wm.cmd.toggleFocusedWindowFloating()",
    ]
    # --- Focus (exact niri-keybinds.ncl split: vim J/K cross workspaces, arrows stay in column) ---
    @ [
      bind "%{mod}+%{nav.left}" "wm.cmd.focus(\"left\")",
      bind "%{mod}+%{nav.right}" "wm.cmd.focus(\"right\")",
      bind "%{mod}+%{nav.down}" "wm.cmd.focusWindowOrWorkspaceDown()",
      bind "%{mod}+%{nav.up}" "wm.cmd.focusWindowOrWorkspaceUp()",
      bind "%{mod}+Left" "wm.cmd.focus(\"left\")",
      bind "%{mod}+Right" "wm.cmd.focus(\"right\")",
      bind "%{mod}+Down" "wm.cmd.focus(\"down\")",
      bind "%{mod}+Up" "wm.cmd.focus(\"up\")",
    ]
    # --- Move columns/windows (exact niri-keybinds.ncl split) ---
    @ [
      bind "%{mod}+Control+%{nav.left}" "wm.cmd.moveColumn(\"left\")",
      bind "%{mod}+Control+%{nav.right}" "wm.cmd.moveColumn(\"right\")",
      bind "%{mod}+Control+%{nav.down}" "wm.cmd.moveWindowDownOrToWorkspaceDown()",
      bind "%{mod}+Control+%{nav.up}" "wm.cmd.moveWindowUpOrToWorkspaceUp()",
      bind "%{mod}+Control+Left" "wm.cmd.moveColumn(\"left\")",
      bind "%{mod}+Control+Right" "wm.cmd.moveColumn(\"right\")",
      bind "%{mod}+Control+Down" "wm.cmd.moveWindowDown()",
      bind "%{mod}+Control+Up" "wm.cmd.moveWindowUp()",
    ]
    # --- Monitors ---
    @ [
      bind "%{mod}+Escape" "wm.cmd.focusMonitor(\"last\")",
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
    # --- Resizing (Niri primary/secondary spans, matching aspen3's +/-10%) ---
    @ [
      bind "%{mod}+Minus" "wm.cmd.setContainerPrimarySpan(\"-%{std.to_string settings.layout.resizePercent}%\")",
      bind "%{mod}+Equal" "wm.cmd.setContainerPrimarySpan(\"+%{std.to_string settings.layout.resizePercent}%\")",
      bind "%{mod}+Shift+Minus" "wm.cmd.setWindowSecondarySpan(\"-%{std.to_string settings.layout.resizePercent}%\")",
      bind "%{mod}+Shift+Equal" "wm.cmd.setWindowSecondarySpan(\"+%{std.to_string settings.layout.resizePercent}%\")",
    ]
    # --- Workspaces (1..10, move column to workspace like Niri) ---
    @ workspace_binds mod "switchWorkspace"
    @ workspace_binds "%{mod}+Shift" "moveColumnToWorkspace"
    # --- Application launchers & clipboard (Niri parity) ---
    @ [
      bind "%{mod}+%{wm.terminal}" "wm.act.launch({ \"/usr/bin/open\", \"-na\", \"@terminal@\" })",
      bind "%{mod}+%{wm.browser}" "wm.act.launch({ \"/bin/sh\", \"-c\", \"@browser@\" })",
      bind "%{mod}+%{wm.fileManager}" "wm.act.launch({ \"/usr/bin/open\", \"-a\", \"Finder\" })",
      bind "%{mod}+%{wm.sysmon}" "wm.act.launch({ \"/usr/bin/open\", \"-na\", \"@terminal@\", \"--args\", \"@sysmon@\" })",
      bind "%{mod}+%{wm.clipboard}" "wm.cmd.openCommandPalette(\"clipboard\")",
    ]
    # --- Cockpit: aspen3's Mod+Slash jump, Mod+D decision deck, Mod+Shift+F flow shield ---
    # r[impl onix.britton-air.cockpit-keys]
    @ [
      bind "%{mod}+Slash" "wm.act.launch({ \"@onix-jump@\" })",
      bind "%{mod}+D" "wm.act.launch({ \"@onix-deck@\" })",
      bind "%{mod}+Shift+F" "wm.act.launch({ \"@onix-flow@\", \"toggle\" })",
    ]
    # --- Rex fleet / Liquid Compute (rex-niri) ---
    @ [
      bind "%{mod}+Control+Return" "wm.act.launch({ \"@rex-niri@\", \"spawn-here\" })",
      bind "%{mod}+Shift+R" "wm.act.launch({ \"@rex-niri@\", \"picker\" })",
      bind "%{mod}+Shift+A" "wm.act.launch({ \"@rex-niri@\", \"next-attention\" })",
      bind "%{mod}+Control+D" "wm.act.launch({ \"@rex-niri@\", \"desk\", \"restore\" })",
      bind "%{mod}+Control+P" "wm.act.launch({ \"@rex-niri@\", \"pour\", \"--picker\" })",
    ],
}
