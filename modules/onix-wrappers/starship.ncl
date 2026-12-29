# Prebuilt SSOT Design-Token-Driven Wrapper Module: Starship (`starship`).
#
# Dynamically imports `design-tokens.ncl` (via `lib.ncl`) to generate
# `starship.toml` with a WCAG-verified `[palettes.onix]` palette and exports
# `STARSHIP_CONFIG=${CONFIG_DIR}/starship.toml` with zero Nix and zero shell scripts.

let lib = import "lib.ncl" in

let render_starship_toml = fun p =>
  m%"
# Onix Design Tokens — %{p.label} (%{p.id})
palette = "onix"
add_newline = false
command_timeout = 500

format = "$username$hostname$directory$git_branch$git_status$cmd_duration$status$character"

[palettes.onix]
canvas = "%{p.surface.canvas}"
panel = "%{p.surface.panel}"
elevated = "%{p.surface.elevated}"
hairline = "%{p.surface.hairline}"
ink_primary = "%{p.ink.primary}"
ink_muted = "%{p.ink.muted}"
ink_subtle = "%{p.ink.subtle}"
accent_primary = "%{p.accent.primary}"
accent_secondary = "%{p.accent.secondary}"
accent_tertiary = "%{p.accent.tertiary}"
ok = "%{p.accent.ok}"
warn = "%{p.accent.warn}"
err = "%{p.accent.err}"

[username]
style_user = "bold accent_primary"
style_root = "bold err"
show_always = false

[hostname]
ssh_only = true
style = "bold accent_secondary"
format = "[@$hostname]($style) "

[directory]
style = "bold accent_secondary"
truncation_length = 4
truncate_to_repo = true

[git_branch]
style = "bold accent_tertiary"
format = "[$symbol$branch]($style) "

[git_status]
style = "warn"

[cmd_duration]
min_time = 2000
style = "ink_muted"

[status]
disabled = false
style = "bold err"

[character]
success_symbol = "[>](bold ok)"
error_symbol = "[>](bold err)"
vimcmd_symbol = "[<](bold accent_primary)"
"%
in

fun opts =>
  let pack_id = lib.opt_or opts "pack" lib.default_pack in
  let pack = lib.resolve_pack pack_id in
  let user = lib.opt_or opts "user" "brittonr" in
  let w_name = lib.opt_or opts "name" "starship" in
  let w_bin_name = lib.opt_or opts "bin_name" "starship" in
  let w_executable = lib.opt_or opts "executable" "/etc/profiles/per-user/%{user}/bin/starship" in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    env = lib.merge_override_record { STARSHIP_CONFIG = "${CONFIG_DIR}/starship.toml" } extra_env,
    flags = extra_flags,
    config_files = {
      "starship.toml" = {
        content = render_starship_toml pack,
        permissions = "0444",
      },
    },
  }
