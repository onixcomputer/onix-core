# Niri keybindings — source of truth.
#
# Structured binding definitions that get rendered to KDL by the Nix
# stub. Imports keymap.ncl for key names, apps.ncl for app identifiers,
# and settings.ncl for layout values.
#
# Three binding types:
#   action — built-in niri action (e.g. close-window)
#   spawn  — launch a process with args (@placeholder@ for store paths)
#   raw    — pre-formatted KDL action string (for complex one-offs)
#
# Consumed by: niri-keybinds.nix (renders to KDL)
# Validated at `ncl export` time.
#
# Workflow:
#   1. Edit this file
#   2. Run: ncl export inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl
#   3. Commit .ncl
let keymap = import "../../base/keymap.ncl" in
let settings = import "../../base/settings.ncl" in

let mod = keymap.modifiers.wm in
let nav = keymap.nav in
let wm = keymap.wm in

# Uppercase helper for nav keys (niri wants H not h)
let up = fun s =>
  let bytes = std.string.to_number (std.string.substring 0 1 s |> std.string.uppercase |> std.string.from_enum) in
  "%{std.string.uppercase s}"
in

# Actually, Nickel's std.string.uppercase works on the whole string
let up = std.string.uppercase in

let msg = fun command =>
  ["@noctalia-shell@", "msg", command]
in

let msg_with_arg = fun command arg =>
  ["@noctalia-shell@", "msg", command, arg]
in

let resize_pct = "%{std.to_string settings.layout.resizePercent}%%" in

# --- Niri action name registry ---
let valid_actions = [
  "close-window",
  "consume-or-expel-window-left",
  "consume-or-expel-window-right",
  "focus-column-left",
  "focus-column-right",
  "focus-monitor-down",
  "focus-monitor-left",
  "focus-monitor-previous",
  "focus-monitor-right",
  "focus-monitor-up",
  "focus-window-down",
  "focus-window-or-workspace-down",
  "focus-window-or-workspace-up",
  "focus-window-up",
  "focus-workspace",
  "focus-workspace-down",
  "focus-workspace-up",
  "fullscreen-window",
  "maximize-column",
  "move-column-left",
  "move-column-right",
  "move-column-to-monitor-down",
  "move-column-to-monitor-left",
  "move-column-to-monitor-right",
  "move-column-to-monitor-up",
  "move-column-to-workspace",
  "move-window-down",
  "move-window-down-or-to-workspace-down",
  "move-window-up",
  "move-window-up-or-to-workspace-up",
  "power-off-monitors",
  "screenshot-screen",
  "set-column-width",
  "set-window-height",
  "show-hotkey-overlay",
  "switch-preset-column-width",
  "toggle-column-tabbed-display",
  "toggle-overview",
  "toggle-window-floating",
]
in

let NiriAction =
  std.contract.from_validator (match {
    value if std.is_string value && std.array.elem value valid_actions => 'Ok,
    value if std.is_string value =>
      'Error { message = "unknown niri action: \"%{value}\"" },
    _ => 'Error { message = "action must be a string" },
  }
  )
in

let NonEmpty =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty string" },
  }
  )
in

# --- Binding record types ---
let ActionBinding = {
  key | NonEmpty,
  action | NiriAction,
  args | String | optional,
  comment | String | optional,
}
in

let SpawnBinding = {
  key | NonEmpty,
  spawn | Array String,
  comment | String | optional,
}
in

let RawBinding = {
  key | NonEmpty,
  raw | NonEmpty,
  comment | String | optional,
}
in

# --- Directional binding generators ---
# vim_binds: only vim nav keys (hjkl)
let vim_binds = fun modifier left_action right_action up_action down_action =>
  [
    { key = "%{modifier}+%{up nav.left}", action = left_action },
    { key = "%{modifier}+%{up nav.right}", action = right_action },
    { key = "%{modifier}+%{up nav.up}", action = up_action },
    { key = "%{modifier}+%{up nav.down}", action = down_action },
  ]
in

# dir_binds: vim keys + arrow keys
let dir_binds = fun modifier left_action right_action up_action down_action =>
  vim_binds modifier left_action right_action up_action down_action
  @ [
    { key = "%{modifier}+Left", action = left_action },
    { key = "%{modifier}+Right", action = right_action },
    { key = "%{modifier}+Up", action = up_action },
    { key = "%{modifier}+Down", action = down_action },
  ]
in

# --- Workspace binding generator ---
let workspace_focus =
  std.array.generate
    (fun i =>
      let n = i + 1 in
      let key_char = if n == 10 then "0" else std.to_string n in
      { key = "%{mod}+%{key_char}", action = "focus-workspace", args = std.to_string n }
    )
    10
in

let workspace_move =
  std.array.generate
    (fun i =>
      let n = i + 1 in
      let key_char = if n == 10 then "0" else std.to_string n in
      { key = "%{mod}+Shift+%{key_char}", action = "move-column-to-workspace", args = std.to_string n }
    )
    10
in

{
  # --- Window management ---
  windowManagement | Array ActionBinding = [
    { key = "%{mod}+Shift+Slash", action = "show-hotkey-overlay" },
    { key = "%{mod}+%{wm.close}", action = "close-window" },
    { key = "%{mod}+%{wm.toggleTabs}", action = "toggle-column-tabbed-display" },
    { key = "%{mod}+%{wm.fullscreen}", action = "fullscreen-window" },
    { key = "%{mod}+%{wm.maxColumn}", action = "maximize-column" },
    { key = "%{mod}+%{wm.presetWidth}", action = "switch-preset-column-width" },
    { key = "%{mod}+%{wm.overview}", action = "toggle-overview" },
    { key = "%{mod}+Shift+O", action = "power-off-monitors" },
  ],

  windowManagementSpawn | Array SpawnBinding = [
    { key = "%{mod}+Y", spawn = ["toggle-sticky-window"] },
    { key = "%{mod}+%{wm.reload}", spawn = ["niri", "msg", "action", "load-config-file"] },
  ],

  # --- Focus (vim + arrow variants) ---
  # Vim keys use workspace-crossing up/down; arrows use simpler window-only.
  # Alt chords are left unbound for Herdr's terminal prefix.
  focusNav | Array ActionBinding =
    vim_binds
      mod
      "focus-column-left"
      "focus-column-right"
      "focus-window-or-workspace-up"
      "focus-window-or-workspace-down"
    @ [
      # Arrow keys — simpler up/down (no workspace crossing)
      { key = "%{mod}+Left", action = "focus-column-left" },
      { key = "%{mod}+Right", action = "focus-column-right" },
      { key = "%{mod}+Up", action = "focus-window-up" },
      { key = "%{mod}+Down", action = "focus-window-down" },
      { key = "%{mod}+WheelScrollUp", action = "focus-workspace-up" },
      { key = "%{mod}+WheelScrollDown", action = "focus-workspace-down" },
    ],

  # --- Move windows (vim + arrow) ---
  # Vim uses workspace-crossing; arrows use simpler window-only
  moveNav | Array ActionBinding =
    vim_binds
      "%{mod}+Control"
      "move-column-left"
      "move-column-right"
      "move-window-up-or-to-workspace-up"
      "move-window-down-or-to-workspace-down"
    @ [
      { key = "%{mod}+Control+Left", action = "move-column-left" },
      { key = "%{mod}+Control+Right", action = "move-column-right" },
      { key = "%{mod}+Control+Up", action = "move-window-up" },
      { key = "%{mod}+Control+Down", action = "move-window-down" },
    ],

  # --- Monitor focus (vim + arrow) ---
  monitorNav | Array ActionBinding =
    [{ key = "%{mod}+Escape", action = "focus-monitor-previous" }]
    @ dir_binds
      "%{mod}+Shift"
      "focus-monitor-left"
      "focus-monitor-right"
      "focus-monitor-up"
      "focus-monitor-down",

  # --- Move to monitor (vim + arrow) ---
  monitorMove | Array ActionBinding =
    dir_binds
      "%{mod}+Control+Shift"
      "move-column-to-monitor-left"
      "move-column-to-monitor-right"
      "move-column-to-monitor-up"
      "move-column-to-monitor-down",

  # --- Column operations ---
  columns | Array ActionBinding = [
    { key = "%{mod}+BracketLeft", action = "consume-or-expel-window-left" },
    { key = "%{mod}+BracketRight", action = "consume-or-expel-window-right" },
  ],

  # --- Resizing ---
  resize | Array RawBinding = [
    { key = "%{mod}+Minus", raw = "set-column-width \"-%{resize_pct}\"" },
    { key = "%{mod}+Equal", raw = "set-column-width \"+%{resize_pct}\"" },
    { key = "%{mod}+Shift+Minus", raw = "set-window-height \"-%{resize_pct}\"" },
    { key = "%{mod}+Shift+Equal", raw = "set-window-height \"+%{resize_pct}\"" },
  ],

  # --- Workspaces (generated from count) ---
  workspaceFocus | Array ActionBinding = workspace_focus,
  workspaceMove | Array ActionBinding = workspace_move,

  # --- Application launchers ---
  applications | Array SpawnBinding = [
    { key = "%{mod}+%{wm.terminal}", spawn = ["@terminal@"] },
    { key = "%{mod}+Shift+%{wm.terminal}", spawn = ["sh", "-c", "@terminal@ --directory $(@xcwd@)"] },
    { key = "%{mod}+%{wm.fileManager}", spawn = ["sh", "-c", "@terminal@ --directory $(@xcwd@) @fileManager@"] },
    { key = "%{mod}+%{wm.browser}", spawn = ["@browser@"] },
    { key = "%{mod}+%{wm.sysmon}", spawn = ["@terminal@", "@sysmon@"] },
    { key = "%{mod}+Period", spawn = ["bemoji", "-t"], comment = "Emoji picker" },
    { key = "%{mod}+Control+W", spawn = ["@terminal@", "impala"], comment = "WiFi TUI" },
    { key = "%{mod}+Control+B", spawn = ["@terminal@", "bluetui"], comment = "Bluetooth TUI" },
  ],

  # --- Noctalia IPC ---
  noctalia | Array SpawnBinding = [
    { key = "%{mod}+%{wm.launcher}", spawn = msg_with_arg "panel-toggle" "launcher" },
    { key = "%{mod}+%{wm.clipboard}", spawn = msg_with_arg "panel-toggle" "clipboard" },
    { key = "%{mod}+N", spawn = msg_with_arg "panel-toggle" "control-center" },
    { key = "%{mod}+G", spawn = msg_with_arg "panel-toggle" "session" },
    { key = "%{mod}+%{wm.themeToggle}", spawn = msg "theme-mode-toggle" },
    { key = "%{mod}+Shift+T", spawn = ["onix-theme", "pick"], comment = "Interactive Onix theme pack picker" },
    { key = "%{mod}+Alt+T", spawn = ["onix-theme", "toggle-mode"], comment = "Toggle paired dark/light Onix theme pack" },
    { key = "%{mod}+Comma", spawn = msg "notification-clear-active" },
    { key = "%{mod}+Shift+Comma", spawn = msg "notification-clear-history" },
    { key = "%{mod}+Shift+Escape", spawn = msg_with_arg "session" "lock", comment = "Lock screen" },
    { key = "%{mod}+Shift+W", spawn = msg_with_arg "panel-toggle" "wallpaper" },
  ],

  # --- Media / hardware keys ---
  media | Array SpawnBinding = [
    { key = "XF86AudioRaiseVolume", spawn = msg "volume-up" },
    { key = "XF86AudioLowerVolume", spawn = msg "volume-down" },
    { key = "XF86AudioMute", spawn = msg "volume-mute" },
    { key = "XF86AudioMicMute", spawn = msg "mic-mute" },
    { key = "XF86AudioNext", spawn = ["playerctl", "next"] },
    { key = "XF86AudioPause", spawn = ["playerctl", "play-pause"] },
    { key = "XF86AudioPlay", spawn = ["playerctl", "play-pause"] },
    { key = "XF86AudioPrev", spawn = ["playerctl", "previous"] },
    { key = "XF86MonBrightnessUp", spawn = msg_with_arg "brightness-up" "@brightness-target@" },
    { key = "XF86MonBrightnessDown", spawn = msg_with_arg "brightness-down" "@brightness-target@" },
    {
      key = "XF86Launch3",
      spawn = msg_with_arg "panel-toggle" "control-center",
      comment = "ASUS ROG/Armoury hardware button",
    },
    { key = "%{mod}+TouchpadScrollUp", spawn = msg "volume-up" },
    { key = "%{mod}+TouchpadScrollDown", spawn = msg "volume-down" },
  ],

  # --- Screenshots & recording ---
  capture | Array SpawnBinding = [
    { key = "%{mod}+%{wm.screenshot}", spawn = ["screenshot-region"] },
    { key = "%{mod}+Print", spawn = ["screenshot-screen-edit"] },
    { key = "%{mod}+Shift+P", spawn = ["color-picker"] },
    { key = "%{mod}+Control+R", spawn = ["record-region"] },
    { key = "%{mod}+Shift+%{wm.close}", spawn = ["record-stop"] },
  ],

  # --- Cockpit: command palette, keybinds cheatsheet, jump, capture, decision deck, flow shield ---
  # (cockpit.nix, deck.nix). Mod+Alt+Space (command palette) and Mod+Alt+Slash
  # (searchable keybinds cheatsheet, paired with Mod+Slash jump and Mod+Shift+Slash
  # overlay) are unbound across niri-keybinds.ncl (including Continuity Mod+Alt+{H,P,N,V,C}
  # and theme binds Mod+Shift+T / Mod+Alt+T) and safe with Earwig's bare Super+Alt
  # hold-to-talk (a third key discards recording). Mod+C/Mod+Shift+C are unbound;
  # voice capture falls back to typing without Earwig. Mod+T is the theme toggle,
  # so the deck takes the unbound Mod+D; Mod+Shift+F toggles the flow shield.
  cockpit | Array SpawnBinding = [
    { key = "%{mod}+Alt+Space", spawn = ["onix-menu"], comment = "OnixOS command palette" },
    { key = "%{mod}+Alt+Slash", spawn = ["onix-keys"], comment = "Searchable Niri keybinds cheatsheet" },
    { key = "%{mod}+Slash", spawn = ["onix-jump"], comment = "Jump to window, session, repo or Kiln" },
    { key = "%{mod}+C", spawn = ["onix-voice-capture"], comment = "Start/stop voice capture" },
    { key = "%{mod}+Shift+C", spawn = ["onix-voice-capture", "--type"], comment = "Typed capture" },
    { key = "%{mod}+D", spawn = ["onix-deck", "--spawn"], comment = "Decision deck (closes at inbox zero)" },
    { key = "%{mod}+Shift+F", spawn = ["onix-flow", "toggle", "--deck"], comment = "Toggle flow shield; Return Brief on exit" },
  ],

  # --- Rex fleet (rex-niri) ---
  # Mod+Shift+Return is bound to local terminal-in-xcwd and Mod+Shift+R to
  # niri reload, so Rex takes the unbound Mod+Control+Return, Mod+R,
  # Mod+Shift+A, Mod+Control+P, Mod+Control+D, and Mod+Grave chords.
  rex | Array SpawnBinding = [
    { key = "%{mod}+Control+Return", spawn = ["rex-niri", "spawn-here"], comment = "New Rex tile on focused host + CWD" },
    { key = "%{mod}+R", spawn = ["rex-niri", "picker"], comment = "Rex fleet / pane / port picker" },
    { key = "%{mod}+Shift+A", spawn = ["rex-niri", "next-attention", "--pair"], comment = "Jump to next blocked/error Rex agent and pair onix-deck if cards wait" },
    { key = "%{mod}+Control+P", spawn = ["rex-niri", "pour", "--picker"], comment = "Live Pour focused Rex session to another host" },
    { key = "%{mod}+Control+D", spawn = ["rex-niri", "desk", "restore"], comment = "Restore Follow-Me Desk layout" },
    { key = "%{mod}+Grave", spawn = ["rex-quick-toggle"], comment = "Persistent Quake / Quick-Terminal overlay" },
  ],

  # --- Continuity (Pixel / Mac Handoff, virtual-display apps, camera, clipboard ring) ---
  # Uses Mod+Alt+* chords (zero collisions with vim/monitor/Rex/Herdr/cockpit/theme binds).
  continuity | Array SpawnBinding = [
    { key = "%{mod}+Alt+H", spawn = ["rex-niri", "handoff"], comment = "Continuity Handoff (Pixel / Mac)" },
    { key = "%{mod}+Alt+P", spawn = ["rex-pixel-app", "--pick"], comment = "Continuity Pixel virtual-display app picker" },
    { key = "%{mod}+Alt+N", spawn = ["rex-niri", "reply-notif"], comment = "Continuity mirrored notification reply" },
    { key = "%{mod}+Alt+V", spawn = ["rex-niri", "clip-history"], comment = "Continuity universal clipboard ring" },
    { key = "%{mod}+Alt+C", spawn = ["rex-pixel-camera"], comment = "Continuity Pixel camera" },
  ],

  # r[impl onix.aspen3.earwig.shortcuts]
  # Rendered only on hosts that enable Earwig; Mod+Space remains the launcher.
  dictation | Array SpawnBinding = [
    { key = "%{mod}+%{wm.dictationToggle}", spawn = ["@earwig@", "toggle"] },
    { key = "%{mod}+%{wm.dictationCancel}", spawn = ["@earwig@", "cancel"] },
  ],

  captureActions | Array ActionBinding = [
    { key = "Print", action = "screenshot-screen" },
  ],
}
