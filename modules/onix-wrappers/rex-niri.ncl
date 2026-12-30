# Prebuilt Zero-Shell Wrapper Module: Rex-Niri (`rex-niri`).
#
# Replaces the Nix `makeWrapper` shell shim from `rex-niri.nix` with a
# BLAKE3-sealed zero-shell `mantle.wrapper.v1` wrapper using `env_default`
# (`TERMINAL` and `REX_NIRI_TERMINAL`, defaulting to `"kitty"` or configurable
# `terminal` option) — zero Nix, zero bash/sh scripts.

let lib = import "lib.ncl" in

fun opts =>
  let user = lib.opt_or opts "user" "brittonr" in
  let w_name = lib.opt_or opts "name" "rex-niri" in
  let w_bin_name = lib.opt_or opts "bin_name" "rex-niri" in
  let w_executable = lib.opt_or opts "executable" "/etc/profiles/per-user/%{user}/bin/rex-niri" in
  let terminal = lib.opt_or opts "terminal" "kitty" in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_env_default = lib.opt_or opts "extra_env_default" {} in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    env = extra_env,
    env_default =
      lib.merge_override_record
        {
          TERMINAL = terminal,
          REX_NIRI_TERMINAL = terminal,
        }
        extra_env_default,
    flags = extra_flags,
  }
