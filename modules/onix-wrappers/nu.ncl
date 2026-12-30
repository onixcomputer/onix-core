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

let mantle_direnv_hook = {
  code: {|before, after|
    let active_dir = ($env._MANTLE_DIRENV_ACTIVE_DIR? | default "")
    if ($active_dir != "") and ($active_dir != $after) {
      let prev_env = ($env._MANTLE_DIRENV_PREV_ENV? | default {})
      let added_keys = ($env._MANTLE_DIRENV_ADDED_KEYS? | default [])
      for k in $added_keys {
        if ($k in $env) { hide-env $k }
      }
      if not ($prev_env | is-empty) {
        load-env $prev_env
      }
      if ("_MANTLE_DIRENV_PREV_PATH" in $env) {
        $env.PATH = $env._MANTLE_DIRENV_PREV_PATH
        hide-env _MANTLE_DIRENV_PREV_PATH
      }
      hide-env _MANTLE_DIRENV_ACTIVE_DIR
      if ("_MANTLE_DIRENV_PREV_ENV" in $env) { hide-env _MANTLE_DIRENV_PREV_ENV }
      if ("_MANTLE_DIRENV_ADDED_KEYS" in $env) { hide-env _MANTLE_DIRENV_ADDED_KEYS }
    }

    let has_marker = (
      (($after | path join "crunch.ncl") | path exists)
      or (($after | path join "mantle-project.ncl") | path exists)
      or (($after | path join ".mantle" "devshell-lock") | path exists)
      or (($after | path join "flake.lock") | path exists)
      or (($after | path join "devenv.nix") | path exists)
      or (($after | path join ".devenv" "profile") | path exists)
    )
    if $has_marker and (which mantle | is-not-empty) {
      let res = (do { ^mantle direnv export --format json } | complete)
      if ($res.exit_code == 0) and (not ($res.stdout | str trim | is-empty)) {
        let payload = (try { $res.stdout | from json } catch { {} })
        let env_map = ($payload.env? | default {} | reject --optional PATH)
        let prev_env = (
          $env_map
          | columns
          | reduce -f {} {|k, acc|
              if ($k in $env) {
                $acc | insert $k ($env | get $k)
              } else {
                $acc
              }
            }
        )
        let added_keys = ($env_map | columns | where {|k| not ($k in $env) })
        $env._MANTLE_DIRENV_PREV_PATH = $env.PATH
        $env._MANTLE_DIRENV_PREV_ENV = $prev_env
        $env._MANTLE_DIRENV_ADDED_KEYS = $added_keys
        $env._MANTLE_DIRENV_ACTIVE_DIR = $after
        if not ($env_map | is-empty) {
          load-env $env_map
        }
        let path_entries = ($payload.path_entries? | default [])
        if not ($path_entries | is-empty) {
          $env.PATH = ($path_entries | append $env.PATH | uniq)
        }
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
