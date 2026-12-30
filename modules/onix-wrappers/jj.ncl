# Prebuilt SSOT Design-Token-Driven Wrapper Module: Jujutsu VCS (`jj`).
#
# Dynamically imports `design-tokens.ncl` (via `lib.ncl`) to generate a sealed
# `jj/config.toml` with WCAG-verified palette colors, `ui.editor = "hx"`, and
# `ui.default-command = "status"`, exporting `JJ_CONFIG=${CONFIG_DIR}/jj/config.toml`
# with zero Nix and zero shell scripts.

let lib = import "lib.ncl" in

let render_config_toml = fun p editor default_command =>
  m%"
# Onix Design Tokens — %{p.label} (%{p.id})
[ui]
editor = "%{editor}"
default-command = "%{default_command}"
paginate = "auto"
diff-formatter = ":color-words"
graph.style = "curved"

[colors]
"change_id" = { fg = "%{p.accent.primary}", bold = true }
"commit_id" = { fg = "%{p.accent.secondary}" }
"working_copy" = { fg = "%{p.accent.ok}", bold = true }
"working_copy change_id" = { fg = "%{p.accent.primary}", bold = true }
"bookmark" = { fg = "%{p.accent.tertiary}", bold = true }
"tag" = { fg = "%{p.accent.warn}" }
"conflict" = { fg = "%{p.accent.err}", bold = true }
"error" = { fg = "%{p.accent.err}", bold = true }
"warning" = { fg = "%{p.accent.warn}", bold = true }
"hint" = { fg = "%{p.ink.muted}" }
"timestamp" = { fg = "%{p.ink.subtle}" }
"author" = { fg = "%{p.ansi16.cyan}" }
"empty" = { fg = "%{p.ink.muted}", italic = true }
"description placeholder" = { fg = "%{p.ink.subtle}", italic = true }
"diff added" = { fg = "%{p.accent.ok}" }
"diff removed" = { fg = "%{p.accent.err}" }
"diff modified" = { fg = "%{p.accent.warn}" }
"diff header" = { fg = "%{p.accent.secondary}", bold = true }
"diff hunk_header" = { fg = "%{p.ansi16.magenta}" }
"%
in

fun opts =>
  let pack_id = lib.opt_or opts "pack" lib.default_pack in
  let pack = lib.resolve_pack pack_id in
  let user = lib.opt_or opts "user" "brittonr" in
  let w_name = lib.opt_or opts "name" "jj" in
  let w_bin_name = lib.opt_or opts "bin_name" "jj" in
  let w_executable = lib.opt_or opts "executable" "/etc/profiles/per-user/%{user}/bin/jj" in
  let editor = lib.opt_or opts "editor" "hx" in
  let default_command = lib.opt_or opts "default_command" "status" in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    env = lib.merge_override_record { JJ_CONFIG = "${CONFIG_DIR}/jj/config.toml" } extra_env,
    flags = extra_flags,
    config_files = {
      "jj/config.toml" = {
        content = render_config_toml pack editor default_command,
        permissions = "0444",
      },
    },
  }
