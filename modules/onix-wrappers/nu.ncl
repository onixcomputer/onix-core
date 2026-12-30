# Prebuilt SSOT Design-Token-Driven Wrapper Module: Nushell (`nu`).
#
# Dynamically imports `design-tokens.ncl` (via `lib.ncl`) to seal `nushell/env.nu`
# and `nushell/config.nu` with the active WCAG-verified color theme, compact tables,
# sub-5ms `mantle direnv` hook, and `mantle-home/profile/bin` + `omnibin` PATH wiring
# (zero Nix, zero POSIX shell scripts).

let lib = import "lib.ncl" in

let render_env_nu = fun p =>
  m%"
# Onix Nushell Wrapper Environment — %{p.label} (%{p.id})
$env.ONIX_THEME_PACK = ($env.ONIX_THEME_PACK? | default "%{p.id}")
$env.EDITOR = ($env.EDITOR? | default "hx")

let home_dir = ($env.HOME? | default "")
if ($home_dir | is-not-empty) {
  let profile_bin = ($home_dir | path join ".local/share/mantle-home/profile/bin")
  let omnibin_dir = ($home_dir | path join ".local/share/mantle/omnibin")
  let current_path = ($env.PATH | where {|d| $d != $profile_bin and $d != $omnibin_dir })
  $env.PATH = ([$profile_bin] | append $current_path | append [$omnibin_dir])
}
"%
in

let render_config_nu = fun p =>
  m%"
# Onix Nushell Wrapper Config — %{p.label} (%{p.id})
let onix_theme = {
  separator: "%{p.surface.hairline}"
  leading_trailing_space_bg: { attr: n }
  header: { fg: "%{p.accent.primary}", attr: b }
  empty: "%{p.ink.subtle}"
  bool: "%{p.accent.tertiary}"
  int: "%{p.accent.warn}"
  filesize: "%{p.ansi16.cyan}"
  duration: "%{p.accent.secondary}"
  date: "%{p.ansi16.magenta}"
  range: "%{p.accent.warn}"
  float: "%{p.accent.warn}"
  string: "%{p.ink.primary}"
  nothing: "%{p.ink.subtle}"
  binary: "%{p.ansi16.magenta}"
  cell-path: "%{p.ink.muted}"
  row_index: { fg: "%{p.ink.muted}", attr: b }
  record: "%{p.ink.primary}"
  list: "%{p.ink.primary}"
  block: "%{p.ink.primary}"
  hints: "%{p.ink.subtle}"
  search_result: { fg: "%{p.ink.inverse}", bg: "%{p.accent.primary}" }
  shape_garbage: { fg: "%{p.ink.inverse}", bg: "%{p.accent.err}", attr: b }
  shape_binary: "%{p.ansi16.magenta}"
  shape_bool: "%{p.accent.tertiary}"
  shape_int: "%{p.accent.warn}"
  shape_float: "%{p.accent.warn}"
  shape_string: "%{p.accent.tertiary}"
  shape_string_interpolation: "%{p.ansi16.cyan}"
  shape_filepath: "%{p.accent.secondary}"
  shape_globpattern: "%{p.accent.secondary}"
  shape_variable: "%{p.ansi16.magenta}"
  shape_flag: "%{p.accent.secondary}"
  shape_internalcall: { fg: "%{p.accent.primary}", attr: b }
  shape_external: "%{p.accent.secondary}"
  shape_external_resolved: { fg: "%{p.accent.ok}", attr: b }
  shape_pipe: { fg: "%{p.accent.primary}", attr: b }
  shape_operator: "%{p.accent.primary}"
  shape_keyword: { fg: "%{p.accent.primary}", attr: b }
}

let mantle_direnv_hook = {||
  if (which mantle | is-not-empty) {
    let res = (try { ^mantle direnv export json | complete } catch { { exit_code: 1, stdout: "" } })
    if $res.exit_code == 0 and ($res.stdout | str trim | is-not-empty) {
      let parsed = (try { $res.stdout | from json } catch { {} })
      if ($parsed | describe | str starts-with "record") and ($parsed | is-not-empty) {
        load-env $parsed
      }
    }
  }
}

$env.config = ($env.config | merge {
  show_banner: false
  edit_mode: vi
  color_config: $onix_theme
  table: {
    mode: compact
    index_mode: auto
    trim: {
      methodology: wrapping
      wrapping_try_keep_words: true
    }
  }
  hooks: {
    env_change: {
      PWD: [$mantle_direnv_hook]
    }
  }
})
"%
in

fun opts =>
  let pack_id = lib.opt_or opts "pack" lib.default_pack in
  let pack = lib.resolve_pack pack_id in
  let w_name = lib.opt_or opts "name" "nu" in
  let w_bin_name = lib.opt_or opts "bin_name" "nu" in
  let w_executable = lib.opt_or opts "executable" "/run/current-system/sw/bin/nu" in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    env = lib.merge_override_record { ONIX_NU_THEME_PACK = pack.id } extra_env,
    flags =
      [
        lib.flag "env-config" ["--env-config", "${CONFIG_DIR}/nushell/env.nu"],
        lib.after_flag "config" ["env-config"] ["--config", "${CONFIG_DIR}/nushell/config.nu"],
      ]
      @ extra_flags,
    config_files = {
      "nushell/env.nu" = {
        content = render_env_nu pack,
        permissions = "0444",
      },
      "nushell/config.nu" = {
        content = render_config_nu pack,
        permissions = "0444",
      },
    },
  }
