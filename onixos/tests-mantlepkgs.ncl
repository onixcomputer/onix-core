# Comprehensive Positive & Fail-Closed Negative Tests for `onixos/mantlepkgs/tier1-recipes.ncl`
# and root zero-Nix `mantle-devshell.ncl` (`mantle.devshell.v1`).
fun onix =>
  let catalog = import "mantlepkgs/tier1-recipes.ncl" in
  let validate_catalog = catalog._validate_catalog in
  let required_pkgs = catalog._required_tier1_packages in
  let required_onix_pkgs = catalog._required_onix_core_packages in
  let devshell = import "../mantle-devshell.ncl" in

  let clean_catalog = {
    schema = catalog.schema,
    version = catalog.version,
    target_store_prefix = catalog.target_store_prefix,
    recipes = catalog.recipes,
  }
  in
  let exported_json = std.serialize 'Json clean_catalog in
  let devshell_json = std.serialize 'Json devshell in

  let with_helix = fun patch =>
    clean_catalog
    & {
      recipes | force =
        clean_catalog.recipes
        & {
          helix | force = clean_catalog.recipes.helix & patch,
        },
    }
  in

  [
    # 1. Positive Tier1RecipeCatalog validation & all 12 Tier-1 + 7 Onix-core packages (19 total)
    onix.testing.assert_ok (validate_catalog clean_catalog),
    clean_catalog.schema == "onixos.mantlepkgs.tier1-recipes.v1",
    clean_catalog.version == 1,
    clean_catalog.target_store_prefix == "/mantle/store",
    std.array.length required_pkgs == 12,
    std.array.length required_onix_pkgs == 7,
    std.array.length (std.record.fields clean_catalog.recipes) == 19,
    required_pkgs |> std.array.all (fun k => std.record.has_field k clean_catalog.recipes),
    required_onix_pkgs |> std.array.all (fun k => std.record.has_field k clean_catalog.recipes),
    !(std.string.contains "/nix/store" exported_json),

    # 2. Verify build systems & smoke tests across all 12 Tier-1 + 7 Onix-core recipes
    clean_catalog.recipes.helix.build.system == "cargo",
    clean_catalog.recipes.nushell.build.system == "cargo",
    clean_catalog.recipes.starship.build.system == "cargo",
    clean_catalog.recipes.fuzzel.build.system == "meson",
    clean_catalog.recipes.btop.build.system == "cmake",
    clean_catalog.recipes.jujutsu.build.system == "cargo",
    clean_catalog.recipes.gh.build.system == "go",
    clean_catalog.recipes.ripgrep.build.system == "cargo",
    clean_catalog.recipes.fd.build.system == "cargo",
    clean_catalog.recipes.bat.build.system == "cargo",
    clean_catalog.recipes.eza.build.system == "cargo",
    clean_catalog.recipes.niri.build.system == "cargo",
    clean_catalog.recipes.mantle.build.system == "cargo",
    clean_catalog.recipes.onix.build.system == "cargo",
    clean_catalog.recipes."aspen-vault".build.system == "cargo",
    clean_catalog.recipes."onix-creds-agent".build.system == "cargo",
    clean_catalog.recipes.molten.build.system == "cargo",
    clean_catalog.recipes.kiln2.build.system == "cargo",
    clean_catalog.recipes."onixos-rescue".build.system == "cargo",
    std.record.values clean_catalog.recipes
    |> std.array.all (fun r =>
      r.abi.isolated == true
      && r.abi.rpath_mode == "origin"
      && r.abi.early_cutoff_hash_scope == "public_abi"
      && r.smoke_test.expect_exit == 0
      && std.array.length r.smoke_test.argv > 0
    ),

    # 3. Fail-closed negative cases: schema, store prefix & missing required recipes
    onix.testing.assert_error_contains
      (validate_catalog (clean_catalog & { schema | force = "wrong.schema.v1" }))
      "schema",
    onix.testing.assert_error_contains
      (validate_catalog (clean_catalog & { target_store_prefix | force = "/nix/store" }))
      "/nix/store forbidden",
    onix.testing.assert_error_contains
      (validate_catalog (clean_catalog & { recipes | force = std.record.remove "niri" clean_catalog.recipes }))
      "missing required Tier-1 recipe 'niri'",
    onix.testing.assert_error_contains
      (validate_catalog (clean_catalog & { recipes | force = std.record.remove "mantle" clean_catalog.recipes }))
      "missing required Onix-core recipe 'mantle'",
    onix.testing.assert_error_contains
      (validate_catalog (clean_catalog & { recipes | force = std.record.remove "kiln2" clean_catalog.recipes }))
      "missing required Onix-core recipe 'kiln2'",

    # 4. Fail-closed negative cases: unpinned sources & bad hashes
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { source | force = clean_catalog.recipes.helix.source & { rev | force = "main" } }))
      "source.rev",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { source | force = clean_catalog.recipes.helix.source & { rev | force = "latest" } }))
      "source.rev",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { source | force = clean_catalog.recipes.helix.source & { url | force = "https://github.com/helix-editor/helix/archive/refs/heads/main.tar.gz" } }))
      "source.url",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { source | force = clean_catalog.recipes.helix.source & { url | force = "http://github.com/helix-editor/helix/releases/download/25.07.1/helix.tar.xz" } }))
      "source.url",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { source | force = clean_catalog.recipes.helix.source & { blake3 | force = "not-a-valid-blake3" } }))
      "source.blake3",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { source | force = clean_catalog.recipes.helix.source & { sha256 | force = "md5-bad" } }))
      "source.sha256",

    # 5. Fail-closed negative cases: /nix/store hardcodes & Nixpkgs deps
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { build | force = clean_catalog.recipes.helix.build & { flags | force = ["--prefix=/nix/store/00000000000000000000000000000000-helix"] } }))
      "build.flags",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { build | force = clean_catalog.recipes.helix.build & { env | force = { CC = "/nix/store/00000000000000000000000000000000-gcc/bin/gcc" } } }))
      "/nix/store",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { abi | force = clean_catalog.recipes.helix.abi & { build_deps | force = ["nixpkgs", "cargo"] } }))
      "zero-Nix package slugs",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { abi | force = clean_catalog.recipes.helix.abi & { runtime_deps | force = ["nix-store"] } }))
      "zero-Nix package slugs",

    # 6. Fail-closed negative cases: secret leaks & forbidden loader env vars
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { build | force = clean_catalog.recipes.helix.build & { env | force = { TOKEN = "ghp_1234567890abcdef" } } }))
      "secret leak",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { build | force = clean_catalog.recipes.helix.build & { env | force = { API = "sk-live-secret" } } }))
      "secret leak",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { build | force = clean_catalog.recipes.helix.build & { env | force = { LD_PRELOAD = "/tmp/evil.so" } } }))
      "forbidden build.env var",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { build | force = clean_catalog.recipes.helix.build & { env | force = { DYLD_INSERT_LIBRARIES = "/tmp/evil.dylib" } } }))
      "forbidden build.env var",

    # 7. Fail-closed negative cases: missing/invalid smoke tests & ABI isolation
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { smoke_test | force = { argv = [], expect_exit = 0 } }))
      "smoke_test.argv",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { smoke_test | force = { argv = ["sh", "-c", "hx --version"], expect_exit = 0 } }))
      "must not invoke shell",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { smoke_test | force = { argv = ["other-bin", "--version"], expect_exit = 0 } }))
      "build.output_bins",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { smoke_test | force = { argv = ["hx", "--version"], expect_exit = 1 } }))
      "expect_exit must be 0",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { abi | force = clean_catalog.recipes.helix.abi & { isolated | force = false } }))
      "abi.isolated must be true",
    onix.testing.assert_error_contains
      (validate_catalog (with_helix { abi | force = clean_catalog.recipes.helix.abi & { rpath_mode | force = "nix-rpath" } }))
      "abi.rpath_mode must be 'origin'",

    # 8. Root `mantle-devshell.ncl` (`mantle.devshell.v1`) parity & zero-Nix check
    devshell.schema == "mantle.devshell.v1",
    devshell.name == "onix-core",
    std.array.length devshell.packages > 0,
    devshell.packages |> std.array.all (fun p => std.string.is_match "^/mantle/store/" p),
    !(std.string.contains "/nix/store" devshell_json),
    devshell.path_prepend == [],
    devshell.env.ONIX_DEVSHELL == "onix-core",
    devshell.env.ONIX_ZERO_NIX == "1",
  ]
  |> std.test.assert_all
