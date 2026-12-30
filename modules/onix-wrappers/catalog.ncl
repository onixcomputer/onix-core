# Concrete Onix Prebuilt Wrapper Catalog (`mantle.wrapper.v1`).
#
# Instantiates all 9 design-token-driven & hardened wrappers for the default
# pack (`op-1-field`) plus an algebraic `compose` override demo (`helix_kanagawa`).
# Every entry validates cleanly under `WrapperSpec` and evaluates identically
# under `mantle eval` and `nickel export --format json`.

let lib = import "lib.ncl" in
let helix_mod = import "helix.ncl" in
let fuzzel_mod = import "fuzzel.ncl" in
let btop_mod = import "btop.ncl" in
let starship_mod = import "starship.ncl" in
let curl_mod = import "curl.ncl" in
let gh_mod = import "gh.ncl" in
let jj_mod = import "jj.ncl" in
let nu_mod = import "nu.ncl" in
let rex_niri_mod = import "rex-niri.ncl" in

let base_helix = helix_mod { pack = "op-1-field" } in
let kanagawa_helix = helix_mod { pack = "kanagawa" } in

{
  helix = base_helix,
  fuzzel = fuzzel_mod { pack = "op-1-field" },
  btop = btop_mod { pack = "op-1-field" },
  starship = starship_mod { pack = "op-1-field" },
  curl = curl_mod {},
  gh = gh_mod {},
  jj = jj_mod { pack = "op-1-field" },
  nu = nu_mod { pack = "op-1-field" },
  "rex-niri" = rex_niri_mod {},
  helix_kanagawa =
    lib.compose base_helix {
      name = "helix-kanagawa",
      env = {
        ONIX_THEME_PACK = "kanagawa",
      },
      config_files = {
        "helix/themes/onix.toml" = kanagawa_helix.config_files."helix/themes/onix.toml",
      },
    },
}
