# Prebuilt SSOT Design-Token-Driven Wrapper Module: Helix (`hx`).
#
# Dynamically imports `design-tokens.ncl` (via `lib.ncl`) and `keymap.ncl` to
# generate `helix/config.toml` and `helix/themes/onix.toml`, passing
# `--config ${CONFIG_DIR}/helix/config.toml` and `XDG_CONFIG_HOME=${CONFIG_DIR}`
# with zero Nix and zero shell scripts.

let lib = import "lib.ncl" in
let keymap = import "../../inventory/home-profiles/brittonr/base/keymap.ncl" in

let render_config_toml = fun pack theme_name =>
  m%"
# Onix Helix Wrapper Config — %{pack.label} (%{pack.id})
theme = "%{theme_name}"

[editor]
true-color = true
line-number = "relative"
cursorline = true
bufferline = "multiple"
color-modes = true

[editor.cursor-shape]
insert = "bar"
normal = "block"
select = "underline"

[editor.statusline]
left = ["mode", "spinner", "file-name", "read-only-indicator", "file-modification-indicator"]
right = ["diagnostics", "selections", "position", "file-encoding", "file-type"]

[keys.normal.%{keymap.leader}]
"%{keymap.leaderActions.filePicker}" = "file_picker"
"%{keymap.leaderActions.save}" = ":w"
"%{keymap.leaderActions.quit}" = ":q"
"%{keymap.leaderActions.search}" = "global_search"
"%{keymap.leaderActions.bufferPicker}" = "buffer_picker"
"%{keymap.leaderActions.format}" = ":format"
"%{keymap.leaderActions.close}" = ":buffer-close"
"%
in

let render_theme_toml = fun p =>
  m%"
# Onix Design Tokens — %{p.label} (%{p.id})
"ui.background" = { bg = "%{p.surface.canvas}" }
"ui.text" = { fg = "%{p.ink.primary}" }
"ui.text.focus" = { fg = "%{p.ink.primary}", modifiers = ["bold"] }
"ui.text.inactive" = { fg = "%{p.ink.muted}" }
"ui.statusline" = { fg = "%{p.ink.primary}", bg = "%{p.surface.panel}" }
"ui.statusline.inactive" = { fg = "%{p.ink.muted}", bg = "%{p.surface.panel}" }
"ui.statusline.normal" = { fg = "%{p.ink.inverse}", bg = "%{p.accent.primary}", modifiers = ["bold"] }
"ui.statusline.insert" = { fg = "%{p.ink.inverse}", bg = "%{p.accent.tertiary}", modifiers = ["bold"] }
"ui.statusline.select" = { fg = "%{p.ink.inverse}", bg = "%{p.accent.secondary}", modifiers = ["bold"] }
"ui.cursor" = { fg = "%{p.ansi16.cursorText}", bg = "%{p.ansi16.cursor}" }
"ui.cursor.primary" = { fg = "%{p.ansi16.cursorText}", bg = "%{p.ansi16.cursor}" }
"ui.cursor.match" = { fg = "%{p.accent.primary}", bg = "%{p.surface.selection}", modifiers = ["bold"] }
"ui.selection" = { bg = "%{p.surface.selection}" }
"ui.selection.primary" = { bg = "%{p.surface.selection}" }
"ui.menu" = { fg = "%{p.ink.primary}", bg = "%{p.surface.elevated}" }
"ui.menu.selected" = { fg = "%{p.ink.inverse}", bg = "%{p.accent.primary}", modifiers = ["bold"] }
"ui.popup" = { fg = "%{p.ink.primary}", bg = "%{p.surface.elevated}" }
"ui.window" = { fg = "%{p.surface.hairline}" }
"ui.help" = { fg = "%{p.ink.primary}", bg = "%{p.surface.elevated}" }
"ui.linenr" = { fg = "%{p.ink.subtle}" }
"ui.linenr.selected" = { fg = "%{p.accent.primary}", modifiers = ["bold"] }
"ui.virtual.whitespace" = { fg = "%{p.surface.hairline}" }
"ui.virtual.ruler" = { bg = "%{p.surface.panel}" }
"ui.virtual.indent-guide" = { fg = "%{p.surface.hairline}" }

"keyword" = { fg = "%{p.accent.primary}", modifiers = ["bold"] }
"keyword.control" = { fg = "%{p.accent.primary}", modifiers = ["bold"] }
"function" = { fg = "%{p.accent.secondary}" }
"function.builtin" = { fg = "%{p.accent.secondary}", modifiers = ["bold"] }
"type" = { fg = "%{p.ansi16.cyan}" }
"type.builtin" = { fg = "%{p.ansi16.cyan}", modifiers = ["bold"] }
"string" = { fg = "%{p.accent.tertiary}" }
"string.regexp" = { fg = "%{p.ansi16.lightGreen}", modifiers = ["italic"] }
"comment" = { fg = "%{p.ink.subtle}", modifiers = ["italic"] }
"variable" = { fg = "%{p.ink.primary}" }
"variable.parameter" = { fg = "%{p.ink.muted}" }
"constant" = { fg = "%{p.accent.warn}", modifiers = ["bold"] }
"constant.numeric" = { fg = "%{p.accent.warn}" }
"operator" = { fg = "%{p.accent.primary}" }
"punctuation" = { fg = "%{p.ink.muted}" }
"punctuation.bracket" = { fg = "%{p.ink.muted}" }
"tag" = { fg = "%{p.accent.secondary}", modifiers = ["bold"] }
"attribute" = { fg = "%{p.accent.primary}" }
"namespace" = { fg = "%{p.ansi16.magenta}" }

"diagnostic.error" = { underline = { color = "%{p.accent.err}", style = "curl" } }
"diagnostic.warning" = { underline = { color = "%{p.accent.warn}", style = "curl" } }
"diagnostic.info" = { underline = { color = "%{p.accent.secondary}", style = "curl" } }
"diagnostic.hint" = { underline = { color = "%{p.ink.muted}", style = "curl" } }
"error" = { fg = "%{p.accent.err}", modifiers = ["bold"] }
"warning" = { fg = "%{p.accent.warn}", modifiers = ["bold"] }
"info" = { fg = "%{p.accent.secondary}" }
"hint" = { fg = "%{p.ink.muted}" }

"diff.plus" = { fg = "%{p.accent.ok}" }
"diff.minus" = { fg = "%{p.accent.err}" }
"diff.delta" = { fg = "%{p.accent.warn}" }

rainbow = [
  "%{p.accent.primary}",
  "%{p.accent.secondary}",
  "%{p.accent.tertiary}",
  "%{p.accent.warn}",
  "%{p.ansi16.magenta}",
  "%{p.ansi16.cyan}",
]
"%
in

fun opts =>
  let pack_id = lib.opt_or opts "pack" lib.default_pack in
  let pack = lib.resolve_pack pack_id in
  let user = lib.opt_or opts "user" "brittonr" in
  let w_name = lib.opt_or opts "name" "helix" in
  let w_bin_name = lib.opt_or opts "bin_name" "hx" in
  let w_executable = lib.opt_or opts "executable" "/etc/profiles/per-user/%{user}/bin/hx" in
  let theme_name = lib.opt_or opts "theme_name" "onix" in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    env = lib.merge_override_record { XDG_CONFIG_HOME = "${CONFIG_DIR}" } extra_env,
    flags = [lib.flag "config" ["--config", "${CONFIG_DIR}/helix/config.toml"]] @ extra_flags,
    config_files = {
      "helix/config.toml" = {
        content = render_config_toml pack theme_name,
        permissions = "0444",
      },
      "helix/themes/%{theme_name}.toml" = {
        content = render_theme_toml pack,
        permissions = "0444",
      },
    },
  }
