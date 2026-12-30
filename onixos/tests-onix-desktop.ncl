# Standalone Pure-Nickel Test Suite for:
#   - `onixos/services/onix-desktop.ncl` (Native Zero-Nix OnixOS Service Module)
#   - `modules/onix-home/brittonr.ncl`   (Pure-Nickel `mantle.home-manifest.v1` User Home Manifest)
#
# Evaluate against OnixOS `lib/onix.ncl` with:
#   nickel eval --import-path <onixos>/lib <<< 'let onix = import "onix.ncl" in (import "onixos/tests-onix-desktop.ncl") onix'
fun onix =>
  let design_tokens = import "../inventory/home-profiles/brittonr/base/design-tokens.ncl" in
  let cockpit_manifest = import "../inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl" in
  let niri_keybinds = import "../inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl" in
  let desktop_manifest = import "../modules/onix-desktop/onix-desktop.ncl" in
  let brittonr_home = import "../modules/onix-home/brittonr.ncl" in
  let onix_desktop_mod = (import "services/onix-desktop.ncl") onix in
  let greetd_niri_mod = (import "services/greetd-niri.ncl") onix in

  let mock_desktop_pkgs = {
    jq = "/nix/store/00000000000000000000000000000000-jq",
    niri = "/nix/store/00000000000000000000000000000000-niri",
    nushell = "/nix/store/00000000000000000000000000000000-nushell",
  }
  in
  let mock_greetd_pkgs = {
    fontconfig = "/nix/store/00000000000000000000000000000000-fontconfig",
    "fontconfig-data" = "/nix/store/00000000000000000000000000000000-fontconfig-data",
    greetd = "/nix/store/00000000000000000000000000000000-greetd",
    niri = "/nix/store/00000000000000000000000000000000-niri",
    polkit = "/nix/store/00000000000000000000000000000000-polkit",
    tuigreet = "/nix/store/00000000000000000000000000000000-tuigreet",
    "xdg-desktop-portal" = "/nix/store/00000000000000000000000000000000-xdg-desktop-portal",
    "xdg-desktop-portal-gtk" = "/nix/store/00000000000000000000000000000000-xdg-desktop-portal-gtk",
    "xdg-utils" = "/nix/store/00000000000000000000000000000000-xdg-utils",
    "xwayland-satellite" = "/nix/store/00000000000000000000000000000000-xwayland-satellite",
  }
  in

  let eval_desktop = fun machine overrides =>
    let res =
      onix_desktop_mod.impl (
        onix.testing.mock_args {
          service = "onix-desktop",
          role_name = 'host,
          instance_name = "onix-desktop",
          machine_name = machine,
          settings = onix_desktop_mod.interface.roles.host & overrides,
          packages = mock_desktop_pkgs,
        }
      )
    in
    {
      intent = onix.testing.normalized_intent res.output,
      host = res.output.host | onix.host.HostOutput,
    }
  in

  let greetd_aspen3 =
    (
      greetd_niri_mod.impl (
        onix.testing.mock_args {
          service = "greetd-niri",
          role_name = 'host,
          instance_name = "greetd-niri",
          machine_name = "aspen3",
          settings = greetd_niri_mod.interface.roles.host,
          packages = mock_greetd_pkgs,
        }
      )
    ).output.host
    | onix.host.HostOutput
  in

  # Evaluate both workstation profiles (`aspen3` and `britton-desktop`) + gated-off variant.
  let aspen3 = eval_desktop "aspen3" {} in
  let britton_desktop =
    eval_desktop
      "britton-desktop"
      {
        host_profile | force = "britton-desktop",
        default_pack | force = "tokyo-night",
      }
  in
  let gated_off =
    eval_desktop
      "britton-desktop"
      {
        host_profile | force = "britton-desktop",
        enable_theme_seed | force = false,
        enable_noctalia_sync | force = false,
      }
  in

  # Minimal base host fragment providing `runtime` + `boot` required by `onix.host.merge`.
  let mock_store = fun name => "/nix/store/00000000000000000000000000000000-%{name}" in
  let mock_host_base =
    {
      runtime = {
        bash = mock_store "bash",
        coreutils = mock_store "coreutils",
        findutils = mock_store "findutils",
        gnugrep = mock_store "gnugrep",
        gnused = mock_store "gnused",
        util_linux = mock_store "util-linux",
        util_linux_mount = mock_store "util-linux-mount",
        util_linux_login = mock_store "util-linux-login",
        kmod = mock_store "kmod",
        systemd = mock_store "systemd",
        switch_to_configuration = mock_store "switch-to-configuration",
        busybox_static = mock_store "busybox-static",
        initrd_fsck = mock_store "initrd-fsck",
        linux_pam = mock_store "linux-pam",
      },
      boot = {
        root_device = "zroot/root",
        root_fs_type = "zfs",
      },
    } | onix.host.HostOutput
  in

  # Verify conflict-free OnixOS host merge between `greetd-niri` and `onix-desktop`.
  let merged_aspen3_desktop = onix.host.merge [mock_host_base, greetd_aspen3, aspen3.host] in

  # Parse all 4 emitted JSON files for `aspen3` and `britton-desktop`.
  let a3_cockpit = std.deserialize 'Json aspen3.host.files."onix/cockpit-manifest.json".text in
  let a3_keybinds = std.deserialize 'Json aspen3.host.files."onix/niri-keybinds.json".text in
  let a3_tokens = std.deserialize 'Json aspen3.host.files."onix/design-tokens.json".text in
  let a3_home = std.deserialize 'Json aspen3.host.files."onix-desktop/home-manifest.json".text in

  let bd_tokens = std.deserialize 'Json britton_desktop.host.files."onix/design-tokens.json".text in
  let bd_home = std.deserialize 'Json britton_desktop.host.files."onix-desktop/home-manifest.json".text in
  let bd_helix_meta = std.deserialize 'Json bd_home.files.".config/helix/onix-theme-meta.json".content in
  let bd_prefs = std.deserialize 'Json bd_home.files.".config/onix-theme/preferences.json".content in
  let gated_home = std.deserialize 'Json gated_off.host.files."onix-desktop/home-manifest.json".text in

  # Parse `modules/onix-home/brittonr.ncl` embedded JSON files.
  let bh_cockpit = std.deserialize 'Json brittonr_home.files.".config/onix/mantle-cockpit-manifest.json".content in
  let bh_keybinds = std.deserialize 'Json brittonr_home.files.".config/onix/mantle-niri-keybinds.json".content in
  let bh_desktop = std.deserialize 'Json brittonr_home.files.".config/onix/desktop-manifest.json".content in
  let bh_tokens = std.deserialize 'Json brittonr_home.files.".config/onix/design-tokens-catalog.json".content in
  let bh_helix = std.deserialize 'Json brittonr_home.files.".config/helix/onix-theme-meta.json".content in
  let bh_prefs = std.deserialize 'Json brittonr_home.files.".config/onix-theme/preferences.json".content in

  let count_actions = fun manifest =>
    std.array.fold_left (fun acc c => acc + std.array.length c.actions) 0 manifest.categories
  in
  let count_bindings = fun kb =>
    std.record.to_array kb
    |> std.array.fold_left (fun acc entry => acc + std.array.length entry.value) 0
  in
  let expected_action_count = count_actions cockpit_manifest in
  let expected_binding_count = count_bindings niri_keybinds in
  let expected_pack_count = std.array.length design_tokens.packOrder in

  let has_nix_pkg = fun pkg_name =>
    pkg_name == "nix"
    || pkg_name == "nix-store"
    || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
  in

  let validate_home = onix_desktop_mod._validate_home_manifest in
  let validate_settings = onix_desktop_mod._validate_settings in

  let minimal_valid_home = {
    schema = "mantle.home-manifest.v1",
    version = 1,
    user = "brittonr",
    packages = [],
    files = {
      ".config/onix/test.json" = {
        mode = "immutable",
        permissions = "0444",
        content = "{}",
      },
      ".config/onix/reactive.kdl" = {
        mode = "reactive",
        permissions = "0644",
        reload_hook = "niri-reload",
        content = "binds {}",
      },
    },
    user_units = {
      "noctalia-niri-sync.service" = "[Unit]\nConditionEnvironment=NIRI_SOCKET\n",
    },
    credentials = {
      swarm_news_key = {
        provider = "aspen-vault-iroh",
        unit = "swarm-news.service",
        scope = "machine:aspen3",
        artifact = "swarm-news-client",
        file = "swarm-news.key",
        runtime_rel_path = "swarm-news/swarm-news.key",
      },
    },
    reload_hooks = {
      "niri-reload" = ["niri", "msg", "action", "load-config-file"],
    },
    preflight_workflow = "workflows/onix-desktop-verify.ncl",
  }
  in

  let plain_cfg = {
    session_user = "brittonr",
    default_pack = "op-xy",
    host_profile = "aspen3",
    enable_theme_seed = true,
    enable_noctalia_sync = true,
  }
  in

  [
    # 1. Service module inline tests & OnixOS contract compliance
    onix_desktop_mod.tests,
    onix.testing.assert_namespace aspen3.intent "host",
    onix.testing.assert_namespace britton_desktop.intent "host",
    !(std.array.any has_nix_pkg onix_desktop_mod.interface.packages),

    # 2. Conflict-free merge with `greetd-niri` on `aspen3`
    std.record.has_field "greetd/config.toml" merged_aspen3_desktop.files,
    std.record.has_field "onix/cockpit-manifest.json" merged_aspen3_desktop.files,
    std.record.has_field "onix-desktop/home-manifest.json" merged_aspen3_desktop.files,
    std.record.has_field "noctalia-niri-sync.path" merged_aspen3_desktop.user_units,
    std.record.has_field "noctalia-niri-sync.service" merged_aspen3_desktop.user_units,
    std.record.has_field "onix-theme-seed.service" merged_aspen3_desktop.user_units,

    # 3. `aspen3` SSOT zero-drift assertions (11 packs, 52 actions, 19 keybind groups / 129 bindings)
    expected_pack_count == 11,
    expected_action_count == 52,
    expected_binding_count == 129,
    a3_cockpit.schema == "onix.cockpit.manifest.v1",
    a3_cockpit.mantle_ready == true,
    std.array.length a3_cockpit.categories == 7,
    count_actions a3_cockpit == expected_action_count,
    std.array.length (std.record.fields a3_keybinds) == 19,
    count_bindings a3_keybinds == expected_binding_count,
    std.array.length a3_tokens.packOrder == expected_pack_count,
    std.array.length (std.record.fields a3_tokens.packs) == expected_pack_count,
    a3_tokens.defaultPack == "op-xy",
    a3_tokens.packOrder == design_tokens.packOrder,

    # 4. `aspen3` user units (`ConditionEnvironment=NIRI_SOCKET`, `noctalia.kdl`, `onix-theme-seed.service`)
    aspen3.host.user_units."noctalia-niri-sync.path".sections.Path.PathChanged == "%h/.config/niri/noctalia.kdl",
    aspen3.host.user_units."noctalia-niri-sync.path".wanted_by == ["default.target"],
    aspen3.host.user_units."noctalia-niri-sync.service".sections.Unit.ConditionEnvironment == "NIRI_SOCKET",
    aspen3.host.user_units."noctalia-niri-sync.service".sections.Service.Type == "oneshot",
    aspen3.host.user_units."noctalia-niri-sync.service".sections.Service.ExecStart
      == "%{mock_desktop_pkgs.niri}/bin/niri msg action load-config-file",
    aspen3.host.user_units."onix-theme-seed.service".sections.Service.Type == "oneshot",
    aspen3.host.user_units."onix-theme-seed.service".sections.Unit.PartOf == "graphical-session-pre.target",
    aspen3.host.user_units."onix-theme-seed.service".sections.Unit.Before == "graphical-session.target",
    aspen3.host.user_units."onix-theme-seed.service".wanted_by == ["graphical-session-pre.target"],
    std.string.contains "onix-theme seed --quiet" aspen3.host.user_units."onix-theme-seed.service".sections.Service.ExecStart,

    # 5. `aspen3` projected `home-manifest.json` conforms strictly to `mantle.home-manifest.v1`
    onix.testing.assert_ok (validate_home a3_home),
    a3_home.schema == "mantle.home-manifest.v1",
    a3_home.version == 1,
    a3_home.user == "brittonr",
    std.array.length a3_home.packages == 3,
    !(std.record.has_field "preflight_workflow" a3_home),
    std.string.contains "\"eDP-1\"" a3_home.files.".config/niri/onix-desktop-bindings.kdl".content,
    !(std.string.contains "@terminal@" a3_home.files.".config/niri/onix-desktop-bindings.kdl".content),
    !(std.string.contains "@brightness-target@" a3_home.files.".config/niri/onix-desktop-bindings.kdl".content),
    !(std.string.contains "\"sh\" \"-c\"" a3_home.files.".config/niri/onix-desktop-bindings.kdl".content),

    # 6. `britton-desktop` profile overrides (`tokyo-night`, `current` brightness target, feature gates)
    onix.testing.assert_ok (validate_home bd_home),
    !(std.record.has_field "preflight_workflow" bd_home),
    bd_tokens.defaultPack == "tokyo-night",
    std.array.length bd_tokens.packOrder == 11,
    bd_helix_meta.active_pack == "tokyo-night",
    bd_prefs.pack == "tokyo-night",
    std.string.contains "Tokyo Night" bd_home.files.".config/fuzzel/onix-cockpit.ini".content,
    std.string.contains "\"current\"" bd_home.files.".config/niri/onix-desktop-bindings.kdl".content,
    !(std.string.contains "\"eDP-1\"" bd_home.files.".config/niri/onix-desktop-bindings.kdl".content),
    britton_desktop.host.environment.ONIX_DESKTOP_PROFILE == "britton-desktop",
    britton_desktop.host.environment.ONIX_DESKTOP_DEFAULT_PACK == "tokyo-night",
    onix.testing.assert_ok (validate_home gated_home),
    !(std.record.has_field "preflight_workflow" gated_home),
    std.record.fields gated_off.host.user_units == [],
    std.record.fields gated_home.user_units == ["mantle-omnibin.service"],
    gated_home.enabled_user_units == {},

    # 6b. Wave C host scripts (`onix-theme-broadcast.nu` & `onix-omni.nu`, mode 0755, zero bash/Python)
    aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".mode == "0755",
    aspen3.host.files."onix-desktop/bin/onix-omni.nu".mode == "0755",
    std.string.contains "#!%{mock_desktop_pkgs.nushell}/bin/nu" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    std.string.contains "#!%{mock_desktop_pkgs.nushell}/bin/nu" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "]10;" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    std.string.contains "]11;" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    std.string.contains "]12;" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    std.string.contains "]4;" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    std.string.contains "oflag=nonblock conv=nocreat,notrunc status=none" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    !(std.string.contains "oflag=nonblock,nocreat" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text),
    std.string.contains ".local/state/onix-theme/state.json" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    std.string.contains ".config/onix-theme/current" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    std.string.contains "kill -q -s 10" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    std.string.contains "/run/onix-hw/form-factor.json" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text,
    !(std.string.contains "/bin/sh" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text),
    !(std.string.contains "/bin/bash" aspen3.host.files."onix-desktop/bin/onix-theme-broadcast.nu".text),
    std.string.contains "niri msg --json windows" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text
      || std.string.contains "msg --json windows" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "fuzzel --dmenu --index" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "sanitize-label" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "is-safe-rex-arg" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "rex-niri open -- $host" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "onix-theme apply $picked" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    !(std.string.contains "onix-theme set" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text),
    std.string.contains "display-result" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "mantle home" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "omnibin" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    std.string.contains "rex-niri" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text,
    !(std.string.contains "/bin/sh" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text),
    !(std.string.contains "/bin/bash" aspen3.host.files."onix-desktop/bin/onix-omni.nu".text),

    # 7. `modules/onix-home/brittonr.ncl` standalone `mantle.home-manifest.v1` checks
    onix.testing.assert_ok (validate_home brittonr_home),
    brittonr_home.schema == "mantle.home-manifest.v1",
    brittonr_home.version == 1,
    brittonr_home.user == "brittonr",
    brittonr_home.packages == [],
    brittonr_home.preflight_workflow == "workflows/onix-desktop-verify.ncl",

    # 7a. Immutable tier (4 files, zero drift vs SSOTs, zero overlap with HM-owned cockpit-manifest/niri-keybinds)
    !(std.record.has_field ".config/onix/cockpit-manifest.json" brittonr_home.files),
    !(std.record.has_field ".config/onix/niri-keybinds.json" brittonr_home.files),
    brittonr_home.files.".config/onix/mantle-cockpit-manifest.json".mode == "immutable",
    brittonr_home.files.".config/onix/mantle-niri-keybinds.json".mode == "immutable",
    brittonr_home.files.".config/onix/desktop-manifest.json".mode == "immutable",
    brittonr_home.files.".config/onix/design-tokens-catalog.json".mode == "immutable",
    count_actions bh_cockpit == 52,
    count_bindings bh_keybinds == 129,
    bh_desktop.schema == "onix.desktop.mantle.v1",
    bh_desktop.zero_nix == true,
    bh_desktop.themes.pack_count == 11,
    bh_desktop.cockpit.action_count == 52,
    std.array.length bh_tokens.packOrder == 11,
    bh_tokens.defaultPack == "op-xy",

    # 7b. Reactive tier (7 files, typed hooks, zero `sh -c`, zero `@placeholder@`)
    brittonr_home.files.".config/niri/onix-desktop-bindings.kdl".mode == "reactive",
    brittonr_home.files.".config/niri/onix-desktop-bindings.kdl".reload_hook == "niri-reload",
    brittonr_home.files.".config/niri/onix-window-rules.kdl".mode == "reactive",
    brittonr_home.files.".config/niri/onix-window-rules.kdl".reload_hook == "niri-reload",
    std.string.contains "open-on-workspace \"1\"" brittonr_home.files.".config/niri/onix-window-rules.kdl".content,
    std.string.contains "open-floating true" brittonr_home.files.".config/niri/onix-window-rules.kdl".content,
    std.string.contains "^btop$" brittonr_home.files.".config/niri/onix-window-rules.kdl".content,
    !(std.string.contains "@sysmon-title@" brittonr_home.files.".config/niri/onix-window-rules.kdl".content),
    brittonr_home.files.".config/fuzzel/onix-cockpit.ini".mode == "reactive",
    brittonr_home.files.".config/fuzzel/onix-cockpit.ini".reload_hook == "onix-theme-seed",
    brittonr_home.files.".config/helix/onix-theme-meta.json".mode == "reactive",
    brittonr_home.files.".config/helix/onix-theme-meta.json".reload_hook == "onix-theme-seed",
    brittonr_home.files.".config/starship-onix.toml".mode == "reactive",
    brittonr_home.files.".config/starship-onix.toml".reload_hook == "onix-theme-broadcast",
    std.string.contains "truncation_length = 3" brittonr_home.files.".config/starship-onix.toml".content,
    std.string.contains "min_time = 0" brittonr_home.files.".config/starship-onix.toml".content,
    brittonr_home.files.".config/nushell/onix-mantle.nu".mode == "reactive",
    std.string.contains "mantle-home/profile/bin" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "mantle/omnibin" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "def mhome" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "def mdoctor" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "def mfix" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "def mrollback" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "def mtheme" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "def msearch" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "def mwrap" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "mantle wrap inspect --json" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "mantle direnv export --format json" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    std.string.contains "onix-theme apply $pack" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    !(std.string.contains "onix-theme set" brittonr_home.files.".config/nushell/onix-mantle.nu".content),
    !(std.string.contains "mantle wrap list" brittonr_home.files.".config/nushell/onix-mantle.nu".content),
    !(std.string.contains "mantle direnv export json" brittonr_home.files.".config/nushell/onix-mantle.nu".content),
    std.string.contains "def mfleet" brittonr_home.files.".config/nushell/onix-mantle.nu".content,
    brittonr_home.files.".config/fish/conf.d/90-onix-mantle.fish".mode == "reactive",
    std.string.contains "mantle-home/profile/bin" brittonr_home.files.".config/fish/conf.d/90-onix-mantle.fish".content,
    std.string.contains "mantle/omnibin" brittonr_home.files.".config/fish/conf.d/90-onix-mantle.fish".content,
    std.string.contains "mantle direnv hook fish" brittonr_home.files.".config/fish/conf.d/90-onix-mantle.fish".content,
    bh_helix.active_pack == "op-xy",
    std.array.length bh_helix.available_packs == 11,
    std.string.contains "Mod+Alt+Space { spawn \"onix-menu\"; }" brittonr_home.files.".config/niri/onix-desktop-bindings.kdl".content,
    std.string.contains "Mod+Alt+O { spawn \"/etc/onix-desktop/bin/onix-omni.nu\"; }" brittonr_home.files.".config/niri/onix-desktop-bindings.kdl".content,
    std.string.contains "Mod+Shift+T { spawn \"onix-theme\" \"pick\"; }" brittonr_home.files.".config/niri/onix-desktop-bindings.kdl".content,
    !(std.string.contains "\"sh\" \"-c\"" brittonr_home.files.".config/niri/onix-desktop-bindings.kdl".content),
    !(std.string.contains "@terminal@" brittonr_home.files.".config/niri/onix-desktop-bindings.kdl".content),

    # 7c. Seeded tier (2 write-once mutable configs, no reload_hook)
    brittonr_home.files.".config/onix-theme/preferences.json".mode == "seeded",
    !(std.record.has_field "reload_hook" brittonr_home.files.".config/onix-theme/preferences.json"),
    bh_prefs.pack == "op-xy",
    bh_prefs.mode == "dark",
    brittonr_home.files.".config/onix/local-overrides.kdl".mode == "seeded",
    !(std.record.has_field "reload_hook" brittonr_home.files.".config/onix/local-overrides.kdl"),

    # 7d. User units, enabled_user_units, aspen-vault-iroh credentials (strictly tmpfs runtime_rel_path), and pure-argv reload hooks
    std.string.contains "PathChanged=%h/.config/niri/noctalia.kdl" brittonr_home.user_units."noctalia-niri-sync.path",
    std.string.contains "ConditionEnvironment=NIRI_SOCKET" brittonr_home.user_units."noctalia-niri-sync.service",
    std.string.contains "Environment=ONIX_DESKTOP_PROFILE=aspen3" brittonr_home.user_units."onix-theme-seed.service",
    std.string.contains "WantedBy=graphical-session-pre.target" brittonr_home.user_units."onix-theme-seed.service",
    std.string.contains "ConditionFileIsExecutable=/run/current-system/sw/bin/mantle" brittonr_home.user_units."mantle-omnibin.service",
    !(std.string.contains "ConditionPathIsExecutable" brittonr_home.user_units."mantle-omnibin.service"),
    std.string.contains "ConditionPathExists=/dev/fuse" brittonr_home.user_units."mantle-omnibin.service",
    std.string.contains "mantle mount omnibin --mountpoint %h/.local/share/mantle/omnibin" brittonr_home.user_units."mantle-omnibin.service",
    brittonr_home.enabled_user_units."noctalia-niri-sync.path" == ["default.target"],
    brittonr_home.enabled_user_units."onix-theme-seed.service" == ["graphical-session-pre.target"],
    brittonr_home.credentials.swarm_news_key.provider == "aspen-vault-iroh",
    brittonr_home.credentials.swarm_news_key.scope == "machine:brittonr-aspen3",
    brittonr_home.credentials.swarm_news_key.file == "swarm-news.key",
    brittonr_home.credentials.swarm_news_key.runtime_rel_path == "swarm-news/swarm-news.key",
    brittonr_home.credentials.kiln_client_token.provider == "aspen-vault-iroh",
    brittonr_home.credentials.kiln_client_token.scope == "machine:brittonr-aspen3",
    brittonr_home.credentials.kiln_client_token.file == "kiln-client.token",
    brittonr_home.credentials.kiln_client_token.runtime_rel_path == "kiln-fleet/kiln-client.token",
    a3_home.credentials.swarm_news_key.scope == "machine:brittonr-aspen3",
    a3_home.credentials.kiln_client_token.scope == "machine:brittonr-aspen3",
    (
      std.deserialize 'Json (eval_desktop "aspen3" { vault_credential_scope = "shared" }).host.files."onix-desktop/home-manifest.json".text
    ).credentials.swarm_news_key.scope == "shared",
    onix.testing.assert_ok
      (validate_settings (plain_cfg & { vault_credential_scope = "machine:brittonr-aspen3" })),
    onix.testing.assert_error_contains
      (validate_settings (plain_cfg & { vault_credential_scope = "user" }))
      "vault_credential_scope",
    brittonr_home.reload_hooks."niri-reload" == ["niri", "msg", "action", "load-config-file"],
    brittonr_home.reload_hooks."onix-theme-seed" == ["onix-theme", "seed", "--quiet"],
    brittonr_home.reload_hooks."onix-theme-broadcast" == ["/etc/onix-desktop/bin/onix-theme-broadcast.nu"],

    # 8. Zero drift between `modules/onix-home/brittonr.ncl` and `aspen3`'s `home-manifest.json`
    #    (host-built `/etc/onix-desktop/home-manifest.json` intentionally omits `preflight_workflow`)
    std.record.fields brittonr_home.files == std.record.fields a3_home.files,
    brittonr_home.files == a3_home.files,
    brittonr_home.credentials == a3_home.credentials,
    brittonr_home.reload_hooks == a3_home.reload_hooks,
    brittonr_home.enabled_user_units == a3_home.enabled_user_units,
    !(std.record.has_field "preflight_workflow" a3_home),
    std.record.fields brittonr_home.user_units == std.record.fields a3_home.user_units,
    brittonr_home.user_units."onix-theme-seed.service" == a3_home.user_units."onix-theme-seed.service",
    brittonr_home.user_units."mantle-omnibin.service" == a3_home.user_units."mantle-omnibin.service",

    # 9. Negative fail-closed validation tests (settings + mantle.home-manifest.v1)
    onix.testing.assert_ok (validate_settings plain_cfg),
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { session_user | force = "root" })) "root forbidden",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { default_pack | force = "bad-pack" })) "default_pack",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { host_profile | force = "aspen2" })) "host_profile",

    onix.testing.assert_ok (validate_home minimal_valid_home),
    onix.testing.assert_error_contains (validate_home (minimal_valid_home & { extra_unknown = true })) "unknown top-level",
    onix.testing.assert_error_contains (validate_home (minimal_valid_home & { schema | force = "wrong.v1" })) "schema",
    onix.testing.assert_error_contains (validate_home (minimal_valid_home & { version | force = 2 })) "version",
    onix.testing.assert_error_contains (validate_home (minimal_valid_home & { user | force = "root" })) "unprivileged",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { files | force = { "../escape" = { mode = "immutable", content = "x" } } }))
      "clean relative path",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { files | force = { "/etc/passwd" = { mode = "immutable", content = "x" } } }))
      "clean relative path",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            files | force = {
              "a/b" = { mode = "immutable", content = "x" },
              "a/b-c" = { mode = "immutable", content = "y" },
              "a/b/d" = { mode = "immutable", content = "z" },
            },
          }
        )
      )
      "overlapping parent/child",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            files | force = {
              ".config/systemd/user/noctalia-niri-sync.service" = { mode = "immutable", content = "clash" },
            },
          }
        )
      )
      "duplicate managed path",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            credentials | force = {
              cred_a = {
                provider = "aspen-vault-iroh",
                unit = "swarm-news.service",
                scope = "machine:aspen3",
                artifact = "swarm-news-client",
                file = "swarm-news.key",
                runtime_rel_path = "shared/secret.key",
              },
              cred_b = {
                provider = "aspen-vault-iroh",
                unit = "kiln-fleet-agent.service",
                scope = "machine:aspen3",
                artifact = "kiln-fleet-client",
                file = "kiln-client.token",
                runtime_rel_path = "shared/secret.key",
              },
            },
          }
        )
      )
      "duplicate managed path",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["sh", "-c", "echo bad"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["csh", "-c", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["tcsh", "-c", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["bash", "--command", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["zsh", "-1c", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["busybox", "sh", "-c", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["toybox", "sh", "-c", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["env", "bash", "-c", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["env", "env", "sh", "-c", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["env", "env", "niri", "msg"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["env", "-S", "sh -c id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["env", "-a", "safe", "sh", "-c", "id"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { reload_hooks | force = { "niri-reload" = ["env"] } }))
      "sh -c",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            files | force = {
              ".config/onix/x.kdl" = { mode = "reactive", reload_hook = "nonexistent-hook", content = "x" },
            },
          }
        )
      )
      "unknown reload_hook",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            files | force = {
              ".config/onix/x.json" = { mode = "immutable", reload_hook = "niri-reload", content = "{}" },
            },
          }
        )
      )
      "only allowed on reactive",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            files | force = {
              ".config/onix/x.json" = { mode = "immutable", permissions = "0000", content = "{}" },
            },
          }
        )
      )
      "invalid permissions",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            files | force = {
              ".config/onix/x.json" = {
                mode = "immutable",
                content = "{}",
                source_path = "/mantle/store/abc-pkg/x.json",
              },
            },
          }
        )
      )
      "exactly one of source_path or content",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            credentials | force = {
              bad_cred = {
                provider = "aspen-vault-socket",
                unit = "swarm-news.service",
                scope = "machine:aspen3",
                artifact = "swarm-news-client",
                file = "bad.key",
              },
            },
          }
        )
      )
      "aspen-vault-iroh",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            credentials | force = {
              bad_scope = {
                provider = "aspen-vault-iroh",
                unit = "swarm-news.service",
                scope = "user",
                artifact = "swarm-news-client",
                file = "bad.key",
              },
            },
          }
        )
      )
      "scope",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            credentials | force = {
              bad_file = {
                provider = "aspen-vault-iroh",
                unit = "swarm-news.service",
                scope = "machine:aspen3",
                artifact = "swarm-news-client",
                file = ".local/share/onix/credentials/bad.key",
              },
            },
          }
        )
      )
      "safe single vault filename",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            credentials | force = {
              bad_unit_colon = {
                provider = "aspen-vault-iroh",
                unit = "foo:bar.service",
                scope = "machine:aspen3",
                artifact = "swarm-news-client",
                file = "bad.key",
              },
            },
          }
        )
      )
      "unit",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            credentials | force = {
              deep_rel = {
                provider = "aspen-vault-iroh",
                unit = "swarm-news.service",
                scope = "machine:aspen3",
                artifact = "swarm-news-client",
                file = "bad.key",
                runtime_rel_path = std.array.generate (fun _ => "d") 33 |> std.string.join "/",
              },
            },
          }
        )
      )
      "runtime_rel_path",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            credentials | force = {
              long_rel = {
                provider = "aspen-vault-iroh",
                unit = "swarm-news.service",
                scope = "machine:aspen3",
                artifact = "swarm-news-client",
                file = "bad.key",
                runtime_rel_path =
                  "%{std.array.generate (fun _ => "a") 512 |> std.string.join ""}/%{std.array.generate (fun _ => "b") 512 |> std.string.join ""}",
              },
            },
          }
        )
      )
      "runtime_rel_path",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            user_units | force = {
              "%{std.array.generate (fun _ => "u") 121 |> std.string.join ""}.service" = "[Unit]\nDescription=too long\n",
            },
          }
        )
      )
      "unit name",
    onix.testing.assert_ok (
      validate_home (
        minimal_valid_home
        & {
          user_units | force = {
            "%{std.array.generate (fun _ => "u") 120 |> std.string.join ""}.service" = "[Unit]\nDescription=max len 128\n",
          },
          credentials | force = {
            shared_scoped = {
              provider = "aspen-vault-iroh",
              unit = "swarm-news.service",
              scope = "shared",
              artifact = "swarm-news-client",
              file = "machine.key",
              runtime_rel_path = std.array.generate (fun _ => "d") 32 |> std.string.join "/",
            },
            machine_scoped = {
              provider = "aspen-vault-iroh",
              unit = "kiln-fleet-agent.service",
              scope = "machine:aspen3",
              artifact = "kiln-fleet-client",
              file = "kiln.token",
              runtime_rel_path = "kiln/kiln.token",
            },
          },
        }
      )
    ),
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            packages | force = [
              { name = "niri", store_path = "/mantle/store/aaa-niri" },
              { name = "niri", store_path = "/mantle/store/bbb-niri" },
            ],
          }
        )
      )
      "duplicate package name",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            user_units | force = {
              "noctalia-niri-sync.service" = "   \n\t ",
            },
          }
        )
      )
      "non-empty NUL-free",
    # 9a-parity. Rust <-> Nickel user_units parity: accept .socket & .target, reject .mount / ':' / '..'
    onix.testing.assert_ok (
      validate_home (
        minimal_valid_home
        & {
          user_units | force = {
            "yubikey-agent.socket" = "[Unit]\nDescription=YubiKey SSH Agent Socket\n[Socket]\nListenStream=%t/yubikey-agent/yubikey-agent.sock\n",
            "tray.target" = "[Unit]\nDescription=System Tray Target\n",
          },
          enabled_user_units = {
            "yubikey-agent.socket" = ["sockets.target"],
            "tray.target" = ["graphical-session.target"],
          },
        }
      )
    ),
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            user_units | force = {
              "mnt-data.mount" = "[Unit]\nDescription=forbidden mount unit\n",
            },
          }
        )
      )
      "unit name",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            user_units | force = {
              "foo:bar.socket" = "[Unit]\nDescription=forbidden colon\n",
            },
          }
        )
      )
      "unit name",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            user_units | force = {
              "bad..unit.target" = "[Unit]\nDescription=forbidden traversal\n",
            },
          }
        )
      )
      "unit name",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { packages | force = ["/etc/evil-pkg"] }))
      "invalid store path",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { preflight_workflow | force = "../outside.ncl" }))
      "preflight_workflow",

    # 9b. enabled_user_units fail-closed validation (matching mantle-home-core)
    onix.testing.assert_ok (
      validate_home (
        minimal_valid_home
        & {
          enabled_user_units = {
            "noctalia-niri-sync.service" = ["default.target", "graphical-session.target"],
          },
        }
      )
    ),
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { enabled_user_units = { "missing.service" = ["default.target"] } }))
      "not declared in user_units",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { enabled_user_units = { "noctalia-niri-sync.service" = [] } }))
      "non-empty",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            enabled_user_units = {
              "noctalia-niri-sync.service" = [
                "t1.target",
                "t2.target",
                "t3.target",
                "t4.target",
                "t5.target",
                "t6.target",
                "t7.target",
                "t8.target",
                "t9.target",
              ],
            },
          }
        )
      )
      "maximum of 8",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { enabled_user_units = { "noctalia-niri-sync.service" = ["bad..x.target"] } }))
      "invalid target",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { enabled_user_units = { "noctalia-niri-sync.service" = ["bad:x.target"] } }))
      "invalid target",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { enabled_user_units = { "noctalia-niri-sync.service" = ["not-a-target.service"] } }))
      "invalid target",
    onix.testing.assert_error_contains
      (validate_home (minimal_valid_home & { enabled_user_units = { "noctalia-niri-sync.service" = ["default.target", "default.target"] } }))
      "duplicate target",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            files | force = {
              ".config/systemd/user/default.target.wants/noctalia-niri-sync.service" = { mode = "immutable", content = "clash" },
            },
            enabled_user_units = {
              "noctalia-niri-sync.service" = ["default.target"],
            },
          }
        )
      )
      "duplicate managed path",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            files | force = {
              ".config/systemd/user/default.target.wants" = { mode = "immutable", content = "clash" },
            },
            enabled_user_units = {
              "noctalia-niri-sync.service" = ["default.target"],
            },
          }
        )
      )
      "overlapping parent/child",

    # 9c. Audit #677 LOW-A: .local/share/mantle-home/profile overlap parity when packages is non-empty
    onix.testing.assert_ok (
      validate_home (
        minimal_valid_home
        & {
          packages | force = [],
          files | force = {
            ".local/share/mantle-home/profile" = { mode = "immutable", content = "ok when packages empty" },
          },
        }
      )
    ),
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            packages | force = [{ name = "niri", store_path = "/mantle/store/aaa-niri" }],
            files | force = {
              ".local/share/mantle-home/profile" = { mode = "immutable", content = "exact clash" },
            },
          }
        )
      )
      "duplicate managed path",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            packages | force = [{ name = "niri", store_path = "/mantle/store/aaa-niri" }],
            files | force = {
              ".local/share/mantle-home" = { mode = "immutable", content = "parent clash" },
            },
          }
        )
      )
      "overlapping parent/child",
    onix.testing.assert_error_contains
      (
        validate_home (
          minimal_valid_home
          & {
            packages | force = [{ name = "niri", store_path = "/nix/store/aaa-niri" }],
            files | force = {
              ".local/share/mantle-home/profile/bin/niri" = { mode = "immutable", content = "child clash" },
            },
          }
        )
      )
      "overlapping parent/child",
  ]
  |> std.test.assert_all
