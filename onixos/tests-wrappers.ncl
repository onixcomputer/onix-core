# Standalone Pure-Nickel Test Suite for:
#   - `onixos/lib/wrapper.ncl` (`WrapperSpec`, `_validate_wrapper_spec`, `wrap`, `compose`, `flag`, `after_flag`, `vault_cred`)
#   - `modules/onix-wrappers/` (prebuilt SSOT design-token-driven wrapper modules + `catalog.ncl` + `helix-default.ncl`)
#
# Registered as `wrappers_suite` in `onixos/tests.ncl`.
fun onix =>
  let wrapper = import "lib/wrapper.ncl" in
  let credentials = import "lib/credentials.ncl" in
  let wlib = import "../modules/onix-wrappers/lib.ncl" in
  let helix_mod = import "../modules/onix-wrappers/helix.ncl" in
  let helix_default = import "../modules/onix-wrappers/helix-default.ncl" in
  let fuzzel_mod = import "../modules/onix-wrappers/fuzzel.ncl" in
  let btop_mod = import "../modules/onix-wrappers/btop.ncl" in
  let starship_mod = import "../modules/onix-wrappers/starship.ncl" in
  let curl_mod = import "../modules/onix-wrappers/curl.ncl" in
  let catalog = import "../modules/onix-wrappers/catalog.ncl" in
  let design_tokens = import "../inventory/home-profiles/brittonr/base/design-tokens.ncl" in

  let validate = wrapper._validate_wrapper_spec in

  let valid_base =
    wrapper.wrap {
      name = "demo-tool",
      bin_name = "demo-tool",
      executable = "/run/current-system/sw/bin/demo-tool",
      env_keep = ["HOME"],
      env_unset = ["LEGACY_VAR"],
      env = {
        BASE_ONLY = "keep-me",
        SHARED_KEY = "from-base",
      },
      path_prepend = ["/run/current-system/sw/bin"],
      path_append = ["/usr/local/bin"],
      flags = [
        wrapper.flag "base-cfg" ["--config", "${CONFIG_DIR}/app.toml"],
        wrapper.after_flag "base-mode" ["base-cfg"] ["--mode", "strict"],
      ],
      config_files = {
        "app.toml" = {
          content = "mode = \"strict\"\n",
          permissions = "0444",
        },
        "theme.toml" = {
          content = "accent = \"#D93B00\"\n",
          permissions = "0444",
        },
      },
      credentials = {
        primary_cred = wrapper.vault_cred "fleet/demo" "primary-token" "DEMO_PRIMARY_TOKEN",
      },
    }
  in

  let composed_full =
    wrapper.compose valid_base {
      name = "demo-tool-composed",
      bin_name = "demo-tool-v2",
      executable = "/run/current-system/sw/bin/demo-tool-v2",
      clean_env = true,
      env_keep = ["HOME", "TERM"],
      env_unset = ["LEGACY_VAR", "DEBUG_LEAK"],
      env = {
        SHARED_KEY = "from-override",
        OVERRIDE_ONLY = "added",
      },
      path_prepend = ["/run/current-system/sw/bin", "/opt/onix/bin"],
      path_append = ["/usr/local/bin", "/opt/extra/bin"],
      flags = [
        # Replace existing same-id node
        wrapper.after_flag "base-mode" ["base-cfg"] ["--mode", "paranoid"],
        # Append new DAG node depending on replaced node
        wrapper.after_flag "extra-json" ["base-mode"] ["--format", "json"],
      ],
      config_files = {
        "theme.toml" = {
          content = "accent = \"#7E9CD8\"\n",
          permissions = "0400",
        },
        "extra.toml" = {
          content = "extra = true\n",
        },
      },
      credentials = {
        secondary_cred = wrapper.vault_cred "fleet/demo" "secondary-token" "DEMO_SECONDARY_TOKEN",
      },
    }
  in

  let catalog_wrappers = [
    catalog.helix,
    catalog.fuzzel,
    catalog.btop,
    catalog.starship,
    catalog.curl,
    catalog.helix_kanagawa,
    helix_default,
  ]
  in

  let catalog_json = std.serialize 'Json catalog in

  let op1_pack = wlib.resolve_pack "op-1-field" in
  let kanagawa_pack = wlib.resolve_pack "kanagawa" in

  let all_packs_helix_valid =
    design_tokens.packOrder
    |> std.array.all (fun pid =>
      let spec = helix_mod { pack = pid } in
      let p = wlib.resolve_pack pid in
      (validate spec == 'Ok)
      && std.string.contains p.surface.canvas spec.config_files."themes/onix.toml".content
      && std.string.contains p.accent.primary spec.config_files."themes/onix.toml".content
    )
  in

  let has_no_forbidden_nix_or_shell = fun s =>
    !(std.string.contains "/nix/store/" s)
    && !(std.string.contains "nix-daemon" s)
    && !(std.string.contains "nix-build" s)
    && !(std.string.contains "nix-store" s)
    && !(std.string.contains "home-manager" s)
    && !(std.string.contains "#!/bin/sh" s)
    && !(std.string.contains "#!/bin/bash" s)
    && !(std.string.contains "#!/usr/bin/env bash" s)
    && !(std.string.contains "#!/usr/bin/env sh" s)
    && !(std.string.contains "#!/usr/bin/env python" s)
  in

  let plain_valid = {
    schema = "mantle.wrapper.v1",
    version = 1,
    name = "probe",
    bin_name = "probe",
    executable = "/run/current-system/sw/bin/probe",
    clean_env = false,
    env_keep = [],
    env_unset = [],
    env = {},
    path_prepend = [],
    path_append = [],
    flags = [],
    config_files = {},
    credentials = {},
  }
  in

  [
    # 1. All 5 prebuilt wrappers + helix_kanagawa + helix-default validate cleanly against WrapperSpec
    catalog_wrappers |> std.array.all (fun w => validate w == 'Ok),
    catalog_wrappers |> std.array.all (fun w => w.schema == "mantle.wrapper.v1" && w.version == 1),
    catalog_wrappers |> std.array.all (fun w => std.string.length (std.serialize 'Json w) > 50),

    # 2. Design-token SSOT verification across all 5 prebuilt wrappers
    # 2a. Helix (op-1-field) + helix-default parity
    catalog.helix == helix_default,
    catalog.helix.bin_name == "hx",
    catalog.helix.env.HELIX_CONFIG_DIR == "${CONFIG_DIR}",
    catalog.helix.flags == [wrapper.flag "config" ["--config", "${CONFIG_DIR}/config.toml"]],
    std.record.has_field "config.toml" catalog.helix.config_files,
    std.record.has_field "themes/onix.toml" catalog.helix.config_files,
    std.string.contains "theme = \"onix\"" catalog.helix.config_files."config.toml".content,
    std.string.contains op1_pack.surface.canvas catalog.helix.config_files."themes/onix.toml".content,
    std.string.contains op1_pack.accent.primary catalog.helix.config_files."themes/onix.toml".content,
    all_packs_helix_valid,

    # 2b. Fuzzel (op-1-field)
    catalog.fuzzel.bin_name == "fuzzel",
    catalog.fuzzel.flags == [wrapper.flag "config" ["--config", "${CONFIG_DIR}/fuzzel.ini"]],
    std.record.has_field "fuzzel.ini" catalog.fuzzel.config_files,
    std.string.contains (wlib.no_hash op1_pack.surface.panel) catalog.fuzzel.config_files."fuzzel.ini".content,
    std.string.contains (wlib.no_hash op1_pack.accent.primary) catalog.fuzzel.config_files."fuzzel.ini".content,
    std.string.contains op1_pack.geometry.fontFamily catalog.fuzzel.config_files."fuzzel.ini".content,

    # 2c. btop (op-1-field)
    catalog.btop.bin_name == "btop",
    catalog.btop.env.XDG_CONFIG_HOME == "${CONFIG_DIR}",
    std.record.has_field "btop/btop.conf" catalog.btop.config_files,
    std.record.has_field "btop/themes/onix.theme" catalog.btop.config_files,
    std.string.contains "color_theme = \"onix\"" catalog.btop.config_files."btop/btop.conf".content,
    std.string.contains op1_pack.surface.canvas catalog.btop.config_files."btop/themes/onix.theme".content,
    std.string.contains op1_pack.accent.primary catalog.btop.config_files."btop/themes/onix.theme".content,

    # 2d. Starship (op-1-field)
    catalog.starship.bin_name == "starship",
    catalog.starship.env.STARSHIP_CONFIG == "${CONFIG_DIR}/starship.toml",
    std.record.has_field "starship.toml" catalog.starship.config_files,
    std.string.contains "palette = \"onix\"" catalog.starship.config_files."starship.toml".content,
    std.string.contains op1_pack.surface.canvas catalog.starship.config_files."starship.toml".content,
    std.string.contains op1_pack.accent.primary catalog.starship.config_files."starship.toml".content,

    # 2e. curl (clean_env + DAG flags + aspen-vault-socket credential binding)
    catalog.curl.bin_name == "curl",
    catalog.curl.clean_env == true,
    catalog.curl.env_keep == ["HOME", "TERM", "SSL_CERT_FILE"],
    std.array.length catalog.curl.flags == 3,
    (std.array.at 0 catalog.curl.flags).id == "fail-with-body",
    (std.array.at 0 catalog.curl.flags).args == ["--fail-with-body"],
    (std.array.at 1 catalog.curl.flags).id == "proto-https",
    (std.array.at 1 catalog.curl.flags).after == ["fail-with-body"],
    (std.array.at 1 catalog.curl.flags).args == ["--proto", "=https"],
    (std.array.at 2 catalog.curl.flags).id == "tls-min",
    (std.array.at 2 catalog.curl.flags).after == ["proto-https"],
    (std.array.at 2 catalog.curl.flags).args == ["--tlsv1.2"],
    catalog.curl.credentials.http_bearer.provider == "aspen-vault-socket",
    catalog.curl.credentials.http_bearer.scope == "fleet/http",
    catalog.curl.credentials.http_bearer.artifact == "bearer-token",
    catalog.curl.credentials.http_bearer.env_var == "ONIX_HTTP_TOKEN",

    # 3. Algebraic `compose` verification
    # 3a. `catalog.helix_kanagawa` changes theme colors while preserving base flags & config.toml
    catalog.helix_kanagawa.name == "helix-kanagawa",
    catalog.helix_kanagawa.bin_name == catalog.helix.bin_name,
    catalog.helix_kanagawa.executable == catalog.helix.executable,
    catalog.helix_kanagawa.flags == catalog.helix.flags,
    catalog.helix_kanagawa.env.HELIX_CONFIG_DIR == "${CONFIG_DIR}",
    catalog.helix_kanagawa.env.ONIX_THEME_PACK == "kanagawa",
    catalog.helix_kanagawa.config_files."config.toml" == catalog.helix.config_files."config.toml",
    std.string.contains kanagawa_pack.surface.canvas catalog.helix_kanagawa.config_files."themes/onix.toml".content,
    std.string.contains kanagawa_pack.accent.primary catalog.helix_kanagawa.config_files."themes/onix.toml".content,
    !(std.string.contains op1_pack.surface.canvas catalog.helix_kanagawa.config_files."themes/onix.toml".content),

    # 3b. Full `compose` merging env, env_keep/unset dedup, path_prepend/append dedup,
    #     replacing same-id flag + appending new DAG node, merging config_files & credentials,
    #     and overriding executable/clean_env/bin_name
    onix.testing.assert_ok (validate composed_full),
    composed_full.name == "demo-tool-composed",
    composed_full.bin_name == "demo-tool-v2",
    composed_full.executable == "/run/current-system/sw/bin/demo-tool-v2",
    composed_full.clean_env == true,
    composed_full.env_keep == ["HOME", "TERM"],
    composed_full.env_unset == ["LEGACY_VAR", "DEBUG_LEAK"],
    composed_full.env.BASE_ONLY == "keep-me",
    composed_full.env.SHARED_KEY == "from-override",
    composed_full.env.OVERRIDE_ONLY == "added",
    composed_full.path_prepend == ["/run/current-system/sw/bin", "/opt/onix/bin"],
    composed_full.path_append == ["/usr/local/bin", "/opt/extra/bin"],
    std.array.length composed_full.flags == 3,
    (std.array.at 0 composed_full.flags).id == "base-cfg",
    (std.array.at 1 composed_full.flags).id == "base-mode",
    (std.array.at 1 composed_full.flags).args == ["--mode", "paranoid"],
    (std.array.at 2 composed_full.flags).id == "extra-json",
    (std.array.at 2 composed_full.flags).after == ["base-mode"],
    composed_full.config_files."app.toml".content == "mode = \"strict\"\n",
    composed_full.config_files."theme.toml".content == "accent = \"#7E9CD8\"\n",
    composed_full.config_files."theme.toml".permissions == "0400",
    composed_full.config_files."extra.toml".permissions == "0444",
    composed_full.credentials.primary_cred.env_var == "DEMO_PRIMARY_TOKEN",
    composed_full.credentials.secondary_cred.env_var == "DEMO_SECONDARY_TOKEN",

    # 4. Fail-closed validation rejection tests
    # 4a. schema & version
    onix.testing.assert_error_contains (validate (plain_valid & { schema | force = "mantle.wrapper.v2" })) "schema",
    onix.testing.assert_error_contains (validate (plain_valid & { version | force = 2 })) "version",

    # 4b. name & bin_name
    onix.testing.assert_error_contains (validate (plain_valid & { name | force = "" })) "name",
    onix.testing.assert_error_contains (validate (plain_valid & { name | force = "../bad" })) "name",
    onix.testing.assert_error_contains (validate (plain_valid & { bin_name | force = "../evil" })) "bin_name",
    onix.testing.assert_error_contains (validate (plain_valid & { bin_name | force = "a/b" })) "bin_name",

    # 4c. executable
    onix.testing.assert_error_contains (validate (plain_valid & { executable | force = "relative/path" })) "executable",
    onix.testing.assert_error_contains (validate (plain_valid & { executable | force = "/usr/bin/%u" })) "executable",
    onix.testing.assert_error_contains (validate (plain_valid & { executable | force = "/usr/bin/../sh" })) "executable",
    onix.testing.assert_error_contains (validate (plain_valid & { executable | force = "/usr/bin/my\nbin" })) "executable",

    # 4d. env / env_keep / env_unset
    onix.testing.assert_error_contains (validate (plain_valid & { env | force = { "1BAD" = "val" } })) "1BAD",
    onix.testing.assert_error_contains (validate (plain_valid & { env_keep | force = ["1BAD"] })) "env_keep",
    onix.testing.assert_error_contains (validate (plain_valid & { env_unset | force = ["BAD-KEY"] })) "env_unset",

    # 4e. path_prepend / path_append
    onix.testing.assert_error_contains (validate (plain_valid & { path_prepend | force = ["/usr/bin:/tmp/evil"] })) "path_prepend",
    onix.testing.assert_error_contains (validate (plain_valid & { path_prepend | force = ["/usr/../etc"] })) "path_prepend",
    onix.testing.assert_error_contains (validate (plain_valid & { path_append | force = ["relative/bin"] })) "path_append",

    # 4f. flags DAG invariants (duplicate id, dangling after/before, self-loop, cycle, empty args)
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            flags | force = [
              wrapper.flag "dup" ["--a"],
              wrapper.flag "dup" ["--b"],
            ],
          }
        )
      )
      "duplicate flag id",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            flags | force = [
              wrapper.after_flag "f1" ["missing-node"] ["--a"],
            ],
          }
        )
      )
      "unknown 'after' reference",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            flags | force = [
              { id = "f1", args = ["--a"], before = ["missing-before"], after = [] },
            ],
          }
        )
      )
      "unknown 'before' reference",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            flags | force = [
              { id = "loop", args = ["--a"], before = ["loop"], after = [] },
            ],
          }
        )
      )
      "self-loop",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            flags | force = [
              { id = "loop", args = ["--a"], before = ["user-args"], after = ["loop"] },
            ],
          }
        )
      )
      "self-loop",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            flags | force = [
              wrapper.after_flag "a" ["b"] ["--a"],
              wrapper.after_flag "b" ["a"] ["--b"],
            ],
          }
        )
      )
      "cycle detected",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            flags | force = [
              { id = "both", args = ["--a"], before = ["user-args"], after = ["user-args"] },
            ],
          }
        )
      )
      "cycle detected",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            flags | force = [
              wrapper.flag "empty" [],
            ],
          }
        )
      )
      "non-empty",

    # 4g. config_files paths & permissions
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            config_files | force = {
              "../escape" = { content = "bad", permissions = "0444" },
            },
          }
        )
      )
      "invalid relative path",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            config_files | force = {
              "/abs" = { content = "bad", permissions = "0444" },
            },
          }
        )
      )
      "invalid relative path",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            config_files | force = {
              "ok.conf" = { content = "ok", permissions = "0000" },
            },
          }
        )
      )
      "invalid permissions",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            config_files | force = {
              "ok.conf" = { content = "ok", permissions = "0888" },
            },
          }
        )
      )
      "invalid permissions",

    # 4h. credentials provider & zero plaintext secrets
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              bad_cred = {
                provider = "plaintext-file",
                scope = "fleet/http",
                artifact = "bearer-token",
                env_var = "TOKEN",
              },
            },
          }
        )
      )
      "aspen-vault-socket",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              bad_env = wrapper.vault_cred "fleet/http" "bearer-token" "1BAD_ENV",
            },
          }
        )
      )
      "invalid env_var",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            token = "inline-secret-forbidden",
          }
        )
      )
      "forbidden inline secret",

    # 5. Zero Nix packages/paths, zero bash/sh/Python scripts, zero Clan vars, zero plaintext secrets
    has_no_forbidden_nix_or_shell catalog_json,
    credentials.assert_zero_clan_vars catalog,
    !(std.string.contains "vars/generators" catalog_json),
    !(std.string.contains "-----BEGIN" catalog_json),
  ]
  |> std.test.assert_all
