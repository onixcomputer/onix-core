# Prebuilt SSOT Design-Token-Driven Wrapper Module: btop (`btop`).
#
# Dynamically imports `design-tokens.ncl` (via `lib.ncl`) to generate
# `btop/btop.conf` and `btop/themes/onix.theme`, exporting
# `XDG_CONFIG_HOME=${CONFIG_DIR}` with zero Nix and zero shell scripts.

let lib = import "lib.ncl" in

let render_btop_conf = fun p update_ms =>
  let rounded = if p.geometry.radius > 0 then "True" else "False" in
  m%"
# Onix btop Wrapper Config — %{p.label} (%{p.id})
color_theme = "onix"
theme_background = False
truecolor = True
vim_keys = True
rounded_corners = %{rounded}
update_ms = %{std.to_string update_ms}
"%
in

let render_btop_theme = fun p =>
  m%"
# Onix Design Tokens — %{p.label} (%{p.id})
theme[main_bg]="%{p.surface.canvas}"
theme[main_fg]="%{p.ink.primary}"
theme[title]="%{p.ink.primary}"
theme[hi_fg]="%{p.accent.primary}"
theme[selected_bg]="%{p.surface.selection}"
theme[selected_fg]="%{p.ink.primary}"
theme[inactive_fg]="%{p.ink.muted}"
theme[proc_misc]="%{p.accent.secondary}"
theme[cpu_box]="%{p.surface.hairline}"
theme[mem_box]="%{p.surface.hairline}"
theme[net_box]="%{p.surface.hairline}"
theme[proc_box]="%{p.surface.hairline}"
theme[div_line]="%{p.surface.hairline}"
theme[temp_start]="%{p.accent.ok}"
theme[temp_mid]="%{p.accent.warn}"
theme[temp_end]="%{p.accent.err}"
theme[cpu_start]="%{p.accent.ok}"
theme[cpu_mid]="%{p.accent.warn}"
theme[cpu_end]="%{p.accent.err}"
theme[free_start]="%{p.accent.ok}"
theme[free_mid]="%{p.accent.warn}"
theme[free_end]="%{p.accent.err}"
theme[cached_start]="%{p.accent.secondary}"
theme[cached_mid]="%{p.accent.warn}"
theme[cached_end]="%{p.accent.err}"
theme[available_start]="%{p.accent.ok}"
theme[available_mid]="%{p.accent.warn}"
theme[available_end]="%{p.accent.err}"
theme[used_start]="%{p.accent.ok}"
theme[used_mid]="%{p.accent.warn}"
theme[used_end]="%{p.accent.err}"
theme[download_start]="%{p.accent.secondary}"
theme[download_mid]="%{p.accent.ok}"
theme[download_end]="%{p.accent.primary}"
theme[upload_start]="%{p.accent.ok}"
theme[upload_mid]="%{p.accent.warn}"
theme[upload_end]="%{p.accent.primary}"
"%
in

fun opts =>
  let pack_id = lib.opt_or opts "pack" lib.default_pack in
  let pack = lib.resolve_pack pack_id in
  let w_name = lib.opt_or opts "name" "btop" in
  let w_bin_name = lib.opt_or opts "bin_name" "btop" in
  let w_executable = lib.opt_or opts "executable" "/run/current-system/sw/bin/btop" in
  let update_ms = lib.opt_or opts "update_ms" 1000 in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    env = lib.merge_override_record { XDG_CONFIG_HOME = "${CONFIG_DIR}" } extra_env,
    flags = extra_flags,
    config_files = {
      "btop/btop.conf" = {
        content = render_btop_conf pack update_ms,
        permissions = "0444",
      },
      "btop/themes/onix.theme" = {
        content = render_btop_theme pack,
        permissions = "0444",
      },
    },
  }
