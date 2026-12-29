# Prebuilt SSOT Design-Token-Driven Wrapper Module: Fuzzel (`fuzzel`).
#
# Dynamically imports `design-tokens.ncl` (via `lib.ncl`) and `launcher.ncl`
# to generate `fuzzel.ini` and pass `--config ${CONFIG_DIR}/fuzzel.ini`
# with zero Nix and zero shell scripts.

let lib = import "lib.ncl" in
let launcher = import "../../inventory/home-profiles/brittonr/base/launcher.ncl" in

let render_fuzzel_ini = fun p =>
  let nh = lib.no_hash in
  m%"
# Onix Design Tokens — %{p.label} (%{p.id})
[main]
font=%{p.geometry.fontFamily}:size=%{std.to_string p.geometry.fontSize}
horizontal-pad=%{std.to_string launcher.fuzzel.horizontalPad}
vertical-pad=%{std.to_string launcher.fuzzel.verticalPad}
inner-pad=%{std.to_string launcher.fuzzel.innerPad}

[colors]
background=%{nh p.surface.panel}f2
text=%{nh p.ink.primary}ff
prompt=%{nh p.accent.primary}ff
placeholder=%{nh p.ink.subtle}ff
input=%{nh p.ink.primary}ff
match=%{nh p.accent.primary}ff
selection=%{nh p.surface.selection}ff
selection-text=%{nh p.ink.primary}ff
selection-match=%{nh p.accent.primary}ff
counter=%{nh p.ink.muted}ff
border=%{nh p.surface.hairline}ff

[border]
width=%{std.to_string p.geometry.borderWidth}
radius=%{std.to_string p.geometry.radius}
"%
in

fun opts =>
  let pack_id = lib.opt_or opts "pack" lib.default_pack in
  let pack = lib.resolve_pack pack_id in
  let user = lib.opt_or opts "user" "brittonr" in
  let w_name = lib.opt_or opts "name" "fuzzel" in
  let w_bin_name = lib.opt_or opts "bin_name" "fuzzel" in
  let w_executable = lib.opt_or opts "executable" "/etc/profiles/per-user/%{user}/bin/fuzzel" in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    env = extra_env,
    flags = [lib.flag "config" ["--config", "${CONFIG_DIR}/fuzzel.ini"]] @ extra_flags,
    config_files = {
      "fuzzel.ini" = {
        content = render_fuzzel_ini pack,
        permissions = "0444",
      },
    },
  }
