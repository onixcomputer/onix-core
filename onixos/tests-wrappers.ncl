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
  let gh_mod = import "../modules/onix-wrappers/gh.ncl" in
  let jj_mod = import "../modules/onix-wrappers/jj.ncl" in
  let nu_mod = import "../modules/onix-wrappers/nu.ncl" in
  let rex_niri_mod = import "../modules/onix-wrappers/rex-niri.ncl" in
  let catalog = import "../modules/onix-wrappers/catalog.ncl" in
  let design_tokens = import "../inventory/home-profiles/brittonr/base/design-tokens.ncl" in

  let validate = wrapper._validate_wrapper_spec in

  let repeat_str = fun chunk count =>
    std.array.generate (fun _ => chunk) count
    |> std.string.join ""
  in

  let env_name_128 = repeat_str "A" 128 in
  let env_name_129 = repeat_str "A" 129 in
  let token_129 = repeat_str "a" 129 in
  let rel_path_600 = "%{repeat_str "a" 300}/%{repeat_str "b" 299}" in
  let rel_path_1025 = "%{repeat_str "a" 512}/%{repeat_str "b" 512}" in
  let rel_path_depth_32 = std.array.generate (fun _ => "d") 32 |> std.string.join "/" in
  let rel_path_depth_33 = std.array.generate (fun _ => "d") 33 |> std.string.join "/" in

  let valid_base =
    wrapper.wrap {
      name = "demo-tool",
      bin_name = "demo-tool",
      executable = "/run/current-system/sw/bin/demo-tool",
      argv0 = "demo-tool",
      env_keep = ["HOME"],
      env_unset = ["LEGACY_VAR"],
      env = {
        BASE_ONLY = "keep-me",
        SHARED_KEY = "from-base",
      },
      env_default = {
        DEFAULT_BASE = "base-val",
        DEFAULT_SHARED = "from-base",
      },
      chdir = "${CONFIG_DIR}",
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
        primary_cred = wrapper.vault_cred "shared" "fleet-demo" "primary.token" "demo-tool.service" "DEMO_PRIMARY_TOKEN",
      },
    }
  in

  let composed_full =
    wrapper.compose valid_base {
      name = "demo-tool-composed",
      bin_name = "demo-tool-v2",
      executable = "/run/current-system/sw/bin/demo-tool-v2",
      argv0 = "demo-tool-v2",
      clean_env = true,
      env_keep = ["HOME", "TERM"],
      env_unset = ["LEGACY_VAR", "DEBUG_LEAK"],
      env = {
        SHARED_KEY = "from-override",
        OVERRIDE_ONLY = "added",
      },
      env_default = {
        DEFAULT_SHARED = "from-override",
        DEFAULT_OVERRIDE = "added-default",
      },
      chdir = "${CONFIG_DIR}/workdir",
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
        secondary_cred = wrapper.vault_cred "machine:aspen3" "fleet-demo" "secondary.token" "demo-tool.service" "DEMO_SECONDARY_TOKEN",
      },
    }
  in

  let curl_with_vault = curl_mod { with_vault_bearer = true } in
  let curl_with_explicit_cred =
    curl_mod {
      bearer_credential = wrapper.vault_cred "machine:aspen3" "api-client" "bearer.tok" "api-client.service" "API_BEARER_TOKEN",
    }
  in
  let alice_helix = helix_mod { user = "alice" } in
  let alice_fuzzel = fuzzel_mod { user = "alice" } in
  let alice_starship = starship_mod { user = "alice" } in
  let gh_with_vault = gh_mod { with_vault_token = true } in
  let custom_gh = gh_mod { executable = "/mantle/store/abc123-gh/bin/gh" } in
  let alice_jj = jj_mod { user = "alice", pack = "kanagawa" } in
  let kanagawa_nu = nu_mod { pack = "kanagawa" } in
  let rio_rex_niri = rex_niri_mod { user = "alice", terminal = "rio" } in

  # Post-"user-args" direct & transitive chains (HIGH-4 regression coverage)
  let post_user_args_wrap =
    wrapper.wrap {
      name = "post-args-demo",
      bin_name = "post-args-demo",
      executable = "/run/current-system/sw/bin/demo",
      flags = [
        wrapper.flag "head" ["--head"],
        { id = "tail-omitted-before", args = ["--tail-1"], after = ["user-args"] },
        wrapper.after_flag "tail-helper" ["user-args"] ["--tail-2"],
        wrapper.after_flag "tail-transitive" ["tail-helper"] ["--tail-3"],
      ],
    }
  in

  let post_user_args_composed =
    wrapper.compose post_user_args_wrap {
      name = "post-args-composed",
      flags = [
        wrapper.after_flag "tail-final" ["tail-transitive"] ["--tail-4"],
      ],
    }
  in

  let catalog_wrappers = [
    catalog.helix,
    catalog.fuzzel,
    catalog.btop,
    catalog.starship,
    catalog.curl,
    catalog.gh,
    catalog.jj,
    catalog.nu,
    catalog."rex-niri",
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
      && std.string.contains p.surface.canvas spec.config_files."helix/themes/onix.toml".content
      && std.string.contains p.accent.primary spec.config_files."helix/themes/onix.toml".content
    )
  in

  let all_packs_jj_valid =
    design_tokens.packOrder
    |> std.array.all (fun pid =>
      let spec = jj_mod { pack = pid } in
      let p = wlib.resolve_pack pid in
      (validate spec == 'Ok)
      && std.string.contains p.accent.primary spec.config_files."jj/config.toml".content
      && std.string.contains p.accent.ok spec.config_files."jj/config.toml".content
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
    # 2a. Helix (op-1-field) + helix-default parity (REAL XDG_CONFIG_HOME discovery, ZERO HELIX_CONFIG_DIR)
    catalog.helix == helix_default,
    catalog.helix.bin_name == "hx",
    catalog.helix.executable == "/etc/profiles/per-user/brittonr/bin/hx",
    alice_helix.executable == "/etc/profiles/per-user/alice/bin/hx",
    catalog.helix.env.XDG_CONFIG_HOME == "${CONFIG_DIR}",
    !(std.record.has_field "HELIX_CONFIG_DIR" catalog.helix.env),
    !(std.string.contains "HELIX_CONFIG_DIR" catalog_json),
    catalog.helix.flags == [wrapper.flag "config" ["--config", "${CONFIG_DIR}/helix/config.toml"]],
    std.record.has_field "helix/config.toml" catalog.helix.config_files,
    std.record.has_field "helix/themes/onix.toml" catalog.helix.config_files,
    std.string.contains "theme = \"onix\"" catalog.helix.config_files."helix/config.toml".content,
    std.string.contains op1_pack.surface.canvas catalog.helix.config_files."helix/themes/onix.toml".content,
    std.string.contains op1_pack.accent.primary catalog.helix.config_files."helix/themes/onix.toml".content,
    all_packs_helix_valid,

    # 2b. Fuzzel (op-1-field)
    catalog.fuzzel.bin_name == "fuzzel",
    catalog.fuzzel.executable == "/etc/profiles/per-user/brittonr/bin/fuzzel",
    alice_fuzzel.executable == "/etc/profiles/per-user/alice/bin/fuzzel",
    catalog.fuzzel.flags == [wrapper.flag "config" ["--config", "${CONFIG_DIR}/fuzzel.ini"]],
    std.record.has_field "fuzzel.ini" catalog.fuzzel.config_files,
    std.string.contains (wlib.no_hash op1_pack.surface.panel) catalog.fuzzel.config_files."fuzzel.ini".content,
    std.string.contains (wlib.no_hash op1_pack.accent.primary) catalog.fuzzel.config_files."fuzzel.ini".content,
    std.string.contains op1_pack.geometry.fontFamily catalog.fuzzel.config_files."fuzzel.ini".content,

    # 2c. btop (op-1-field)
    catalog.btop.bin_name == "btop",
    catalog.btop.executable == "/run/current-system/sw/bin/btop",
    catalog.btop.env.XDG_CONFIG_HOME == "${CONFIG_DIR}",
    std.record.has_field "btop/btop.conf" catalog.btop.config_files,
    std.record.has_field "btop/themes/onix.theme" catalog.btop.config_files,
    std.string.contains "color_theme = \"onix\"" catalog.btop.config_files."btop/btop.conf".content,
    std.string.contains op1_pack.surface.canvas catalog.btop.config_files."btop/themes/onix.theme".content,
    std.string.contains op1_pack.accent.primary catalog.btop.config_files."btop/themes/onix.theme".content,

    # 2d. Starship (op-1-field)
    catalog.starship.bin_name == "starship",
    catalog.starship.executable == "/etc/profiles/per-user/brittonr/bin/starship",
    alice_starship.executable == "/etc/profiles/per-user/alice/bin/starship",
    catalog.starship.env.STARSHIP_CONFIG == "${CONFIG_DIR}/starship.toml",
    std.record.has_field "starship.toml" catalog.starship.config_files,
    std.string.contains "palette = \"onix\"" catalog.starship.config_files."starship.toml".content,
    std.string.contains op1_pack.surface.canvas catalog.starship.config_files."starship.toml".content,
    std.string.contains op1_pack.accent.primary catalog.starship.config_files."starship.toml".content,

    # 2e. curl (clean_env + DAG flags + optional aspen-vault-iroh credential binding)
    catalog.curl.bin_name == "curl",
    catalog.curl.executable == "/run/current-system/sw/bin/curl",
    catalog.curl.clean_env == true,
    catalog.curl.env_keep == ["HOME", "TERM", "SSL_CERT_FILE"],
    std.array.length catalog.curl.flags == 3,
    (std.array.at 0 catalog.curl.flags).id == "fail-with-body",
    (std.array.at 0 catalog.curl.flags).before == ["user-args"],
    (std.array.at 0 catalog.curl.flags).args == ["--fail-with-body"],
    (std.array.at 1 catalog.curl.flags).id == "proto-https",
    (std.array.at 1 catalog.curl.flags).before == [],
    (std.array.at 1 catalog.curl.flags).after == ["fail-with-body"],
    (std.array.at 1 catalog.curl.flags).args == ["--proto", "=https"],
    (std.array.at 2 catalog.curl.flags).id == "tls-min",
    (std.array.at 2 catalog.curl.flags).before == [],
    (std.array.at 2 catalog.curl.flags).after == ["proto-https"],
    (std.array.at 2 catalog.curl.flags).args == ["--tlsv1.2"],
    catalog.curl.credentials == {},
    onix.testing.assert_ok (validate curl_with_vault),
    curl_with_vault.credentials.http_bearer.provider == "aspen-vault-iroh",
    curl_with_vault.credentials.http_bearer.scope == "shared",
    curl_with_vault.credentials.http_bearer.artifact == "fleet-http",
    curl_with_vault.credentials.http_bearer.file == "bearer-token",
    curl_with_vault.credentials.http_bearer.unit == "onix-curl.service",
    curl_with_vault.credentials.http_bearer.env_var == "ONIX_HTTP_TOKEN",
    onix.testing.assert_ok (validate curl_with_explicit_cred),
    curl_with_explicit_cred.credentials.http_bearer.provider == "aspen-vault-iroh",
    curl_with_explicit_cred.credentials.http_bearer.scope == "machine:aspen3",
    curl_with_explicit_cred.credentials.http_bearer.env_var == "API_BEARER_TOKEN",

    # 2f. gh (config.yml + opt-in aspen-vault-iroh GH_TOKEN + system sw/bin/gh path)
    catalog.gh.bin_name == "gh",
    catalog.gh.executable == "/run/current-system/sw/bin/gh",
    custom_gh.executable == "/mantle/store/abc123-gh/bin/gh",
    catalog.gh.env.GH_CONFIG_DIR == "${CONFIG_DIR}/gh",
    catalog.gh.env_default.EDITOR == "hx",
    catalog.gh.env_default.PAGER == "bat -pp",
    std.record.has_field "gh/config.yml" catalog.gh.config_files,
    std.string.contains "editor: hx" catalog.gh.config_files."gh/config.yml".content,
    std.string.contains "pager: bat -pp" catalog.gh.config_files."gh/config.yml".content,
    std.string.contains "git_protocol: ssh" catalog.gh.config_files."gh/config.yml".content,
    catalog.gh.credentials == {},
    onix.testing.assert_ok (validate gh_with_vault),
    gh_with_vault.credentials.gh_token.provider == "aspen-vault-iroh",
    gh_with_vault.credentials.gh_token.scope == "shared",
    gh_with_vault.credentials.gh_token.env_var == "GH_TOKEN",

    # 2g. jj (design-tokens palette colors + ui.editor = hx + ui.default-command = status)
    catalog.jj.bin_name == "jj",
    catalog.jj.executable == "/etc/profiles/per-user/brittonr/bin/jj",
    alice_jj.executable == "/etc/profiles/per-user/alice/bin/jj",
    catalog.jj.env.JJ_CONFIG == "${CONFIG_DIR}/jj/config.toml",
    std.record.has_field "jj/config.toml" catalog.jj.config_files,
    std.string.contains "editor = \"hx\"" catalog.jj.config_files."jj/config.toml".content,
    std.string.contains "default-command = \"status\"" catalog.jj.config_files."jj/config.toml".content,
    std.string.contains op1_pack.accent.primary catalog.jj.config_files."jj/config.toml".content,
    std.string.contains kanagawa_pack.accent.primary alice_jj.config_files."jj/config.toml".content,
    all_packs_jj_valid,

    # 2h. nu (sealed env.nu + config.nu, design-token colors, compact tables, mantle direnv, omnibin PATH)
    catalog.nu.bin_name == "nu",
    catalog.nu.executable == "/run/current-system/sw/bin/nu",
    std.record.has_field "nushell/env.nu" catalog.nu.config_files,
    std.record.has_field "nushell/config.nu" catalog.nu.config_files,
    std.string.contains "mantle-home/profile/bin" catalog.nu.config_files."nushell/env.nu".content,
    std.string.contains "mantle/omnibin" catalog.nu.config_files."nushell/env.nu".content,
    std.string.contains "mantle direnv export --format json" catalog.nu.config_files."nushell/config.nu".content,
    std.string.contains "_MANTLE_DIRENV_PREV_PATH" catalog.nu.config_files."nushell/config.nu".content,
    !(std.string.contains "mantle direnv export json" catalog.nu.config_files."nushell/config.nu".content),
    std.string.contains "mode: compact" catalog.nu.config_files."nushell/config.nu".content,
    std.string.contains op1_pack.accent.primary catalog.nu.config_files."nushell/config.nu".content,
    onix.testing.assert_ok (validate kanagawa_nu),
    std.string.contains kanagawa_pack.accent.primary kanagawa_nu.config_files."nushell/config.nu".content,
    std.array.length catalog.nu.flags == 2,
    (std.array.at 0 catalog.nu.flags).id == "env-config",
    (std.array.at 1 catalog.nu.flags).after == ["env-config"],

    # 2i. rex-niri (zero-shell env_default TERMINAL & REX_NIRI_TERMINAL replacing makeWrapper)
    catalog."rex-niri".bin_name == "rex-niri",
    catalog."rex-niri".executable == "/etc/profiles/per-user/brittonr/bin/rex-niri",
    catalog."rex-niri".env_default.TERMINAL == "kitty",
    catalog."rex-niri".env_default.REX_NIRI_TERMINAL == "kitty",
    onix.testing.assert_ok (validate rio_rex_niri),
    rio_rex_niri.executable == "/etc/profiles/per-user/alice/bin/rex-niri",
    rio_rex_niri.env_default.TERMINAL == "rio",
    rio_rex_niri.env_default.REX_NIRI_TERMINAL == "rio",

    # 3. Algebraic `compose` & post-"user-args" DAG verification
    # 3a. `catalog.helix_kanagawa` changes theme colors while preserving base flags & helix/config.toml
    catalog.helix_kanagawa.name == "helix-kanagawa",
    catalog.helix_kanagawa.bin_name == catalog.helix.bin_name,
    catalog.helix_kanagawa.executable == catalog.helix.executable,
    catalog.helix_kanagawa.flags == catalog.helix.flags,
    catalog.helix_kanagawa.env.XDG_CONFIG_HOME == "${CONFIG_DIR}",
    !(std.record.has_field "HELIX_CONFIG_DIR" catalog.helix_kanagawa.env),
    catalog.helix_kanagawa.env.ONIX_THEME_PACK == "kanagawa",
    catalog.helix_kanagawa.config_files."helix/config.toml" == catalog.helix.config_files."helix/config.toml",
    std.string.contains kanagawa_pack.surface.canvas catalog.helix_kanagawa.config_files."helix/themes/onix.toml".content,
    std.string.contains kanagawa_pack.accent.primary catalog.helix_kanagawa.config_files."helix/themes/onix.toml".content,
    !(std.string.contains op1_pack.surface.canvas catalog.helix_kanagawa.config_files."helix/themes/onix.toml".content),

    # 3b. Full `compose` merging env, env_default, argv0, chdir, env_keep/unset dedup, path_prepend/append dedup,
    #     replacing same-id flag + appending new DAG node, merging config_files & credentials,
    #     and overriding executable/clean_env/bin_name
    onix.testing.assert_ok (validate composed_full),
    composed_full.name == "demo-tool-composed",
    composed_full.bin_name == "demo-tool-v2",
    composed_full.executable == "/run/current-system/sw/bin/demo-tool-v2",
    composed_full.argv0 == "demo-tool-v2",
    composed_full.chdir == "${CONFIG_DIR}/workdir",
    composed_full.clean_env == true,
    composed_full.env_keep == ["HOME", "TERM"],
    composed_full.env_unset == ["LEGACY_VAR", "DEBUG_LEAK"],
    composed_full.env.BASE_ONLY == "keep-me",
    composed_full.env.SHARED_KEY == "from-override",
    composed_full.env.OVERRIDE_ONLY == "added",
    composed_full.env_default.DEFAULT_BASE == "base-val",
    composed_full.env_default.DEFAULT_SHARED == "from-override",
    composed_full.env_default.DEFAULT_OVERRIDE == "added-default",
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
    composed_full.credentials.primary_cred.provider == "aspen-vault-iroh",
    composed_full.credentials.primary_cred.scope == "shared",
    composed_full.credentials.primary_cred.env_var == "DEMO_PRIMARY_TOKEN",
    composed_full.credentials.secondary_cred.provider == "aspen-vault-iroh",
    composed_full.credentials.secondary_cred.scope == "machine:aspen3",
    composed_full.credentials.secondary_cred.env_var == "DEMO_SECONDARY_TOKEN",

    # 3c. Post-"user-args" flags (HIGH-4): direct, omitted `before`, and transitive chains via wrap & compose
    onix.testing.assert_ok (validate post_user_args_wrap),
    onix.testing.assert_ok (validate post_user_args_composed),
    (std.array.at 1 post_user_args_wrap.flags).before == [],
    (std.array.at 1 post_user_args_wrap.flags).after == ["user-args"],
    (std.array.at 2 post_user_args_wrap.flags).before == [],
    (std.array.at 3 post_user_args_wrap.flags).after == ["tail-helper"],
    std.array.length post_user_args_composed.flags == 5,
    (std.array.at 4 post_user_args_composed.flags).id == "tail-final",
    (std.array.at 4 post_user_args_composed.flags).before == [],

    # 3d. Boundary acceptance tests matching mantle-wrap-core (LOW-3)
    onix.testing.assert_ok (validate (plain_valid & { env_keep | force = [env_name_128] })),
    onix.testing.assert_ok (
      validate (
        plain_valid
        & {
          config_files | force = {
            "%{rel_path_600}" = { content = "ok", permissions = "0444" },
          },
        }
      )
    ),
    onix.testing.assert_ok (
      validate (
        plain_valid
        & {
          config_files | force = {
            "%{rel_path_depth_32}" = { content = "ok", permissions = "0444" },
          },
        }
      )
    ),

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

    # 4d. env / env_keep / env_unset (including 128-byte cap from LOW-3)
    onix.testing.assert_error_contains (validate (plain_valid & { env | force = { "1BAD" = "val" } })) "1BAD",
    onix.testing.assert_error_contains (validate (plain_valid & { env_keep | force = ["1BAD"] })) "env_keep",
    onix.testing.assert_error_contains (validate (plain_valid & { env_keep | force = [env_name_129] })) "env_keep",
    onix.testing.assert_error_contains (validate (plain_valid & { env_unset | force = ["BAD-KEY"] })) "env_unset",
    onix.testing.assert_error_contains (validate (plain_valid & { env | force = { "%{env_name_129}" = "val" } })) "invalid env var name",

    # 4e. path_prepend / path_append
    onix.testing.assert_error_contains (validate (plain_valid & { path_prepend | force = ["/usr/bin:/tmp/evil"] })) "path_prepend",
    onix.testing.assert_error_contains (validate (plain_valid & { path_prepend | force = ["/usr/../etc"] })) "path_prepend",
    onix.testing.assert_error_contains (validate (plain_valid & { path_append | force = ["relative/bin"] })) "path_append",

    # 4f. flags DAG invariants (duplicate id, dangling after/before, self-loop, cycles, empty args)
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
              { id = "loop", args = ["--a"], before = [], after = ["loop"] },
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
              wrapper.after_flag "tail" ["user-args"] ["--tail"],
              { id = "bad-back", args = ["--bad"], before = ["user-args"], after = ["tail"] },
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

    # 4g. config_files paths, depth/length bounds, overlap (MEDIUM-3 / LOW-3), & permissions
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
              "%{rel_path_1025}" = { content = "too-long", permissions = "0444" },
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
              "%{rel_path_depth_33}" = { content = "too-deep", permissions = "0444" },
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
              "sub" = { content = "file", permissions = "0444" },
              "sub/child" = { content = "child", permissions = "0444" },
            },
          }
        )
      )
      "overlapping file/directory prefix paths",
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

    # 4c2. argv0, env_default, chdir positive & negative validation (MEDIUM-D parity)
    onix.testing.assert_ok (
      validate (
        plain_valid
        & {
          argv0 = "probe-alias",
          env = { MODE_STATIC = "desk-mode", CACHE_STATIC = "disk-cache" },
          env_default = { PAGER = "less", MODE = "desk-mode", CACHE = "disk-cache", JOB = "task-runner" },
          chdir = "/tmp",
        }
      )
    ),
    onix.testing.assert_ok (validate (plain_valid & { chdir = "${CONFIG_DIR}" })),
    onix.testing.assert_ok (validate (plain_valid & { chdir = "${CONFIG_DIR}/sub/dir" })),
    onix.testing.assert_ok (validate (plain_valid & { chdir = "/" })),
    onix.testing.assert_error_contains (validate (plain_valid & { argv0 = "" })) "argv0",
    onix.testing.assert_error_contains (validate (plain_valid & { argv0 = "bad\nargv0" })) "argv0",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { "1BAD" = "v" } })) "env_default",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { LD_PRELOAD = "/evil.so" } })) "forbidden env var",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { ld_preload = "/evil.so" } })) "forbidden env var",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { aspen_vault_iroh_addr = "iroh://x" } })) "forbidden env var",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { credentials_directory = "/tmp" } })) "forbidden env var",
    onix.testing.assert_error_contains (validate (plain_valid & { env = { ld_preload = "/evil.so" } })) "forbidden env var",
    onix.testing.assert_error_contains (validate (plain_valid & { env = { ASPEN_VAULT_IROH_KEY_FILE = "/tmp/k" } })) "forbidden env var",
    onix.testing.assert_error_contains (validate (plain_valid & { env = { PATH = "/tmp" } })) "forbidden env var",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { API = "sk-live-1234567890" } })) "forbidden inline secret marker",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { API = "sk-proj-abcdef" } })) "forbidden inline secret marker",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { API = "sk-ant-api03-xyz" } })) "forbidden inline secret marker",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { KEY = "-----BEGIN PRIVATE KEY-----" } })) "forbidden inline secret marker",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { GH = "ghp_1234567890" } })) "forbidden inline secret marker",
    onix.testing.assert_error_contains (validate (plain_valid & { env_default = { GH = "github_pat_123456" } })) "forbidden inline secret marker",
    onix.testing.assert_error_contains (validate (plain_valid & { env = { AWS = "AKIAIOSFODNN7EXAMPLE" } })) "forbidden inline secret marker",
    onix.testing.assert_error_contains (validate (plain_valid & { chdir = "relative/path" })) "chdir",
    onix.testing.assert_error_contains (validate (plain_valid & { chdir = "/tmp/../etc" })) "chdir",
    onix.testing.assert_error_contains (validate (plain_valid & { chdir = "${CONFIG_DIR}/../escape" })) "chdir",

    # 4h. credentials token grammar (`aspen-vault-iroh`, `shared` / `machine:<host>`), duplicates/conflicts, & zero plaintext secrets
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              bad_cred = {
                provider = "aspen-vault-socket",
                scope = "shared",
                artifact = "fleet-http",
                file = "bearer-token",
                unit = "onix-curl.service",
                env_var = "TOKEN",
              },
            },
          }
        )
      )
      "aspen-vault-iroh",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              http_cred = {
                provider = "http://127.0.0.1:8443",
                scope = "shared",
                artifact = "fleet-http",
                file = "bearer-token",
                unit = "onix-curl.service",
                env_var = "TOKEN",
              },
            },
          }
        )
      )
      "aspen-vault-iroh",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              user_scope = wrapper.vault_cred "user" "fleet-http" "bearer-token" "onix-curl.service" "TOKEN",
            },
          }
        )
      )
      "invalid scope",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              slash_scope = wrapper.vault_cred "machine:aspen3/sub" "fleet-http" "bearer-token" "onix-curl.service" "TOKEN",
            },
          }
        )
      )
      "invalid scope",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              colon_scope = wrapper.vault_cred "fleet:http" "fleet-http" "bearer-token" "onix-curl.service" "TOKEN",
            },
          }
        )
      )
      "invalid scope",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              _leading_key = wrapper.vault_cred "shared" "fleet-http" "bearer-token" "onix-curl.service" "TOKEN",
            },
          }
        )
      )
      "invalid credential key",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              long_artifact = wrapper.vault_cred "shared" token_129 "bearer-token" "onix-curl.service" "TOKEN",
            },
          }
        )
      )
      "invalid artifact",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              slash_file = wrapper.vault_cred "shared" "fleet-http" "dir/bearer.tok" "onix-curl.service" "TOKEN",
            },
          }
        )
      )
      "invalid file",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              bad_unit = wrapper.vault_cred "shared" "fleet-http" "bearer.tok" "../evil.service" "TOKEN",
            },
          }
        )
      )
      "invalid unit",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              colon_unit = wrapper.vault_cred "shared" "fleet-http" "bearer.tok" "foo:bar.service" "TOKEN",
            },
          }
        )
      )
      "invalid unit",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              bad_env = wrapper.vault_cred "shared" "fleet-http" "bearer-token" "onix-curl.service" "1BAD_ENV",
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
            credentials | force = {
              forbidden_env = wrapper.vault_cred "shared" "fleet-http" "bearer-token" "onix-curl.service" "LD_PRELOAD",
            },
          }
        )
      )
      "forbidden env_var",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              forbidden_env_ci = wrapper.vault_cred "shared" "fleet-http" "bearer-token" "onix-curl.service" "aspen_vault_iroh_addr",
            },
          }
        )
      )
      "forbidden env_var",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            credentials | force = {
              cred_a = wrapper.vault_cred "shared" "fleet-http" "token-a" "onix-curl.service" "SHARED_SECRET",
              cred_b = wrapper.vault_cred "machine:aspen3" "fleet-http" "token-b" "onix-curl.service" "SHARED_SECRET",
            },
          }
        )
      )
      "duplicate env_var",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            env | force = {
              CONFLICT_TOKEN = "not-allowed",
            },
            credentials | force = {
              cred_a = wrapper.vault_cred "shared" "fleet-http" "token-a" "onix-curl.service" "CONFLICT_TOKEN",
            },
          }
        )
      )
      "conflicts with static env",
    onix.testing.assert_error_contains
      (
        validate (
          plain_valid
          & {
            env_default = {
              CONFLICT_DEFAULT = "not-allowed",
            },
            credentials | force = {
              cred_a = wrapper.vault_cred "shared" "fleet-http" "token-a" "onix-curl.service" "CONFLICT_DEFAULT",
            },
          }
        )
      )
      "conflicts with env_default",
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

    # 4i. compose preserves & rejects unknown / forbidden fields on unvalidated `base` (LOW-3)
    onix.testing.assert_error_contains
      (validate (wrapper._compose_raw (plain_valid & { bogus_base = true }) {}))
      "unknown field 'bogus_base'",
    onix.testing.assert_error_contains
      (validate (wrapper._compose_raw (plain_valid & { secret = "leak-from-base" }) {}))
      "forbidden inline secret field 'secret'",

    # 5. Zero Nix packages/paths, zero bash/sh/Python scripts, zero Clan vars, zero plaintext secrets
    has_no_forbidden_nix_or_shell catalog_json,
    credentials.assert_zero_clan_vars catalog,
    !(std.string.contains "vars/generators" catalog_json),
    !(std.string.contains "-----BEGIN" catalog_json),
  ]
  |> std.test.assert_all
