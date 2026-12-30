# Standalone Pure-Nickel Test Suite for:
#   - `onixos/services/mantle-home.ncl` (Native Zero-Nix, Zero-HM OnixOS Home Service)
#   - Shadow-safe `onix-desktop` wiring in `onixos/host/aspen3-inventory.ncl`
#
# Evaluate against OnixOS `lib/onix.ncl` with:
#   mantle eval --import-path <onixos>/lib --import-path . ...
fun onix =>
  let credentials = import "lib/credentials.ncl" in
  let mantle_home_mod = (import "services/mantle-home.ncl") onix in
  let onix_desktop_mod = (import "services/onix-desktop.ncl") onix in
  let greetd_niri_mod = (import "services/greetd-niri.ncl") onix in
  let hm_profiles_mod = (import "services/home-manager-profiles.ncl") onix in
  let aspen3_inv = ((import "host/aspen3-inventory.ncl") onix) | onix.Inventory in
  let aspen3_lock = import "host/aspen3-catalog.lock.ncl" in

  let mock_store = fun name => "/nix/store/00000000000000000000000000000000-%{name}" in
  let mock_mantle_pkgs = {
    "mantle-bin" = mock_store "mantle-bin",
  }
  in
  let mock_desktop_pkgs = {
    jq = mock_store "jq",
    niri = mock_store "niri",
    nushell = mock_store "nushell",
  }
  in
  let mock_greetd_pkgs = {
    fontconfig = mock_store "fontconfig",
    "fontconfig-data" = mock_store "fontconfig-data",
    greetd = mock_store "greetd",
    niri = mock_store "niri",
    polkit = mock_store "polkit",
    tuigreet = mock_store "tuigreet",
    "xdg-desktop-portal" = mock_store "xdg-desktop-portal",
    "xdg-desktop-portal-gtk" = mock_store "xdg-desktop-portal-gtk",
    "xdg-utils" = mock_store "xdg-utils",
    "xwayland-satellite" = mock_store "xwayland-satellite",
  }
  in
  let mock_hm_pkgs = {
    bash = mock_store "bash",
    coreutils = mock_store "coreutils",
    systemd = mock_store "systemd",
    "home-manager-activation" = mock_store "home-manager-activation",
    "home-manager-profile" = mock_store "home-manager-profile",
    gawk = mock_store "gawk",
  }
  in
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

  let eval_mantle_home = fun overrides pkgs =>
    let res =
      mantle_home_mod.impl (
        onix.testing.mock_args {
          service = "mantle-home",
          role_name = 'host,
          instance_name = "mantle-home",
          machine_name = "aspen3",
          settings = mantle_home_mod.interface.roles.host & overrides,
          packages = pkgs,
        }
      )
    in
    {
      output = res.output,
      intent = onix.testing.normalized_intent res.output,
      host = res.output.host,
    }
  in

  let default_res = eval_mantle_home {} mock_mantle_pkgs in
  let default_host = default_res.host | onix.host.HostOutput in

  let no_adopt_res = eval_mantle_home { adopt_existing | force = false } mock_mantle_pkgs in
  let no_adopt_host = no_adopt_res.host | onix.host.HostOutput in

  let hooks_enabled_res = eval_mantle_home { skip_hooks | force = false } mock_mantle_pkgs in
  let hooks_enabled_host = hooks_enabled_res.host | onix.host.HostOutput in

  let no_doctor_res = eval_mantle_home { enable_doctor_timer | force = false } mock_mantle_pkgs in
  let no_doctor_host = no_doctor_res.host | onix.host.HostOutput in

  let extra_pkgs_unresolved =
    eval_mantle_home { extra_system_packages | force = ["gawk", "ripgrep"] } mock_mantle_pkgs
  in
  let extra_pkgs_resolved_host =
    (
      eval_mantle_home
        { extra_system_packages | force = ["mantle-bin", "gawk"] }
        (mock_mantle_pkgs & { gawk = mock_store "gawk" })
    ).host
    | onix.host.HostOutput
  in

  let custom_user_res =
    eval_mantle_home
      {
        username | force = "alice",
        manifest_path | force = "/etc/mantle/alice-home.json",
        mantle_bin | force = "/mantle/store/abc123-mantle/bin/mantle",
        adopt_existing | force = false,
        skip_hooks | force = false,
        skip_credentials | force = true,
        after_units | force = ["home-manager-profile-alice.service", "home-manager-alice.service"],
        extra_mounts | force = ["/home/alice/.claude", "/nix/store", "/mnt/data"],
        doctor_interval | force = "30min",
        aspen_vault_iroh_addr = "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@[::1]:8444",
        aspen_vault_iroh_transport_json | force = "/etc/aspen-vault/custom-iroh.json",
        aspen_vault_iroh_key_file = "/var/lib/aspen-vault/alice-iroh.key",
      }
      mock_mantle_pkgs
  in
  let custom_user_host = custom_user_res.host | onix.host.HostOutput in

  # Evaluate aspen3's actual `mantle-home-aspen3` instance from `aspen3-inventory.ncl`.
  let aspen3_mantle_inst = aspen3_inv.instances."mantle-home-aspen3" in
  let aspen3_mantle_res =
    eval_mantle_home aspen3_mantle_inst.roles.host.settings mock_mantle_pkgs
  in
  let aspen3_mantle_host = aspen3_mantle_res.host | onix.host.HostOutput in

  # Evaluate aspen3's shadow-safe `onix-desktop` instance alongside `greetd-niri`, `hm-aspen3`, and `mantle-home`.
  let aspen3_desktop_inst = aspen3_inv.instances."onix-desktop" in
  let aspen3_desktop_res =
    onix_desktop_mod.impl (
      onix.testing.mock_args {
        service = "onix-desktop",
        role_name = 'host,
        instance_name = "onix-desktop",
        machine_name = "aspen3",
        settings = onix_desktop_mod.interface.roles.host & aspen3_desktop_inst.roles.host.settings,
        packages = mock_desktop_pkgs,
      }
    )
  in
  let aspen3_desktop_host = aspen3_desktop_res.output.host | onix.host.HostOutput in
  let aspen3_greetd_host =
    (
      greetd_niri_mod.impl (
        onix.testing.mock_args {
          service = "greetd-niri",
          role_name = 'host,
          instance_name = "greetd-niri",
          machine_name = "aspen3",
          settings = greetd_niri_mod.interface.roles.host & aspen3_inv.instances."greetd-niri".roles.host.settings,
          packages = mock_greetd_pkgs,
        }
      )
    ).output.host
    | onix.host.HostOutput
  in
  let aspen3_hm_host =
    (
      hm_profiles_mod.impl (
        onix.testing.mock_args {
          service = "home-manager-profiles",
          role_name = 'default,
          instance_name = "hm-aspen3",
          machine_name = "aspen3",
          settings = hm_profiles_mod.interface.roles.default & aspen3_inv.instances."hm-aspen3".roles.default.settings,
          packages = mock_hm_pkgs,
        }
      )
    ).output.host
    | onix.host.HostOutput
  in
  let merged_shadow_desktop =
    onix.host.merge [
      mock_host_base,
      aspen3_greetd_host,
      aspen3_hm_host,
      aspen3_desktop_host,
      aspen3_mantle_host,
    ]
  in

  let apply_unit = default_host.units."mantle-home-brittonr.service" in
  let doctor_svc = default_host.units."mantle-home-doctor-brittonr.service" in
  let doctor_tmr = default_host.units."mantle-home-doctor-brittonr.timer" in
  let aspen3_apply_unit = aspen3_mantle_host.units."mantle-home-brittonr.service" in

  let validate_settings = mantle_home_mod._validate_settings in
  let validate_cred = mantle_home_mod._validate_credential_spec in
  let validate_enabled = mantle_home_mod._validate_enabled_user_units in
  let validate_enabled_with_files = mantle_home_mod._validate_enabled_user_units_with_files in
  let validate_packages_with_files = mantle_home_mod._validate_packages_with_files in
  let validate_dropin_path = mantle_home_mod._validate_systemd_user_dropin_path in
  let validate_files_dropins = mantle_home_mod._validate_files_systemd_dropins in
  let validate_manifest_overlaps = mantle_home_mod._validate_manifest_overlaps in
  let plain_cfg = {
    username = "brittonr",
    manifest_path = "/etc/onix-desktop/home-manifest.json",
    mantle_bin = "/run/current-system/sw/bin/mantle",
    adopt_existing = true,
    skip_hooks = true,
    skip_credentials = false,
    after_units = [],
    extra_mounts = [],
    enable_doctor_timer = true,
    doctor_interval = "6h",
    aspen_vault_iroh_transport_json = null,
    extra_system_packages = [],
  }
  in
  let sample_user_units = {
    "noctalia-niri-sync.path" = "[Unit]\nDescription=watch\n",
    "onix-theme-seed.service" = "[Unit]\nDescription=seed\n",
  }
  in
  let valid_cred = {
    provider = "aspen-vault-iroh",
    scope = "machine:aspen3",
    artifact = "swarm-news-client",
    file = "swarm-news.key",
    unit = "swarm-news.service",
    runtime_rel_path = "swarm-news/swarm-news.key",
  }
  in
  let default_units_json = std.serialize 'Json default_host.units in
  let custom_units_json = std.serialize 'Json custom_user_host.units in
  let aspen3_units_json = std.serialize 'Json aspen3_mantle_host.units in
  let has_nix_pkg = fun pkg_name =>
    pkg_name == "nix"
    || pkg_name == "nix-store"
    || std.string.is_match "(?i)^nix($|[-_])|[-_]nix$" pkg_name
    || std.string.is_match "(?i)^home-manager($|[-_])" pkg_name
  in
  let all_unit_execs =
    default_host.units
    |> std.record.values
    |> std.array.filter_map (fun u =>
      if std.record.has_field "sections" u
      && std.record.has_field "Service" u.sections
      && std.record.has_field "ExecStart" u.sections.Service then
        'Some u.sections.Service.ExecStart
      else
        'None
    )
  in
  let has_forbidden_wrapper = fun cmd =>
    std.string.contains "bash" cmd
    || std.string.contains "/bin/sh" cmd
    || std.string.contains "sh -c" cmd
    || std.string.contains "python" cmd
    || std.string.contains "home-manager" cmd
    || std.string.contains "nix-env" cmd
  in
  let aspen3_desktop_tokens =
    std.deserialize 'Json aspen3_desktop_host.files."onix/design-tokens.json".text
  in
  let aspen3_desktop_home =
    std.deserialize 'Json aspen3_desktop_host.files."onix-desktop/home-manifest.json".text
  in
  # Verify `onix-desktop.impl` lowers cleanly with `__onix_package:*` placeholders
  # (used by `onix build --backend mantle` before `onixos_host::resolve_text`),
  # while `_validate_home_manifest` remains strictly fail-closed on unresolved placeholders.
  let aspen3_desktop_placeholder_host =
    (
      onix_desktop_mod.impl (
        onix.testing.mock_args {
          service = "onix-desktop",
          role_name = 'host,
          instance_name = "onix-desktop",
          machine_name = "aspen3",
          settings = onix_desktop_mod.interface.roles.host & aspen3_desktop_inst.roles.host.settings,
          packages = {
            jq = "__onix_package:jq",
            niri = "__onix_package:niri",
            nushell = "__onix_package:nushell",
          },
        }
      )
    ).output.host
  in
  let aspen3_desktop_placeholder_home =
    std.deserialize 'Json aspen3_desktop_placeholder_host.files."onix-desktop/home-manifest.json".text
  in

  [
    # 1. Service module inline tests, contract compliance, zero Nix packages, catalog parity
    mantle_home_mod.tests,
    onix.testing.assert_namespace default_res.intent "host",
    !(std.array.any has_nix_pkg mantle_home_mod.interface.packages),
    mantle_home_mod.interface.packages
      |> std.array.all (fun pkg => std.record.has_field pkg aspen3_lock.packages),
    default_host.packages == [mock_mantle_pkgs."mantle-bin"],

    # 2. Zero bash/sh/Python scripts and zero Clan vars
    default_host.files == {},
    no_adopt_host.files == {},
    no_doctor_host.files == {},
    custom_user_host.files == {},
    !(std.array.any has_forbidden_wrapper all_unit_execs),
    credentials.assert_zero_clan_vars default_res.output,
    credentials.assert_zero_clan_vars no_adopt_res.output,
    credentials.assert_zero_clan_vars no_doctor_res.output,
    credentials.assert_zero_clan_vars custom_user_res.output,

    # 3. Default unit rendering (`mantle-home-brittonr.service`, doctor service & timer)
    (std.record.fields default_host.units |> std.array.sort std.string.compare)
      == [
        "mantle-home-brittonr.service",
        "mantle-home-doctor-brittonr.service",
        "mantle-home-doctor-brittonr.timer",
      ],
    !(std.string.contains "ASPEN_VAULT_URL" default_units_json),
    !(std.string.contains "ASPEN_VAULT_URL" custom_units_json),
    !(std.string.contains "ASPEN_VAULT_URL" aspen3_units_json),
    !(std.string.contains "aspen-vault-socket" default_units_json),
    apply_unit.sections.Unit.After == ["local-fs.target", "aspen-vault.service"],
    apply_unit.sections.Unit.Wants == ["aspen-vault.service"],
    apply_unit.sections.Unit.Before == "systemd-user-sessions.service",
    apply_unit.sections.Unit.RequiresMountsFor
      == "/home/brittonr /home/brittonr/.config /home/brittonr/.local/state /home/brittonr/.cache /home/brittonr/.claude /home/brittonr/.gemini /home/brittonr/.omp /nix/store",
    apply_unit.sections.Service.Type == "oneshot",
    apply_unit.sections.Service.RemainAfterExit == "yes",
    apply_unit.sections.Service.User == "brittonr",
    apply_unit.sections.Service.Environment
      == [
        "HOME=/home/brittonr",
        "PATH=/etc/profiles/per-user/brittonr/bin:/run/current-system/sw/bin",
      ],
    !(std.record.has_field "LoadCredential" apply_unit.sections.Service),
    !(std.record.has_field "ReadOnlyPaths" apply_unit.sections.Service),
    apply_unit.sections.Service.ExecStart
      == "/run/current-system/sw/bin/mantle home apply --adopt --skip-hooks --json /etc/onix-desktop/home-manifest.json",
    apply_unit.sections.Service.TimeoutStartSec == "120",
    apply_unit.sections.Service."X-StopIfChanged" == "false",
    apply_unit.wanted_by == ["multi-user.target"],

    doctor_svc.sections.Unit.After == ["mantle-home-brittonr.service"],
    doctor_svc.sections.Unit.RequiresMountsFor
      == "/home/brittonr /home/brittonr/.config /home/brittonr/.local/state /home/brittonr/.cache /home/brittonr/.claude /home/brittonr/.gemini /home/brittonr/.omp /nix/store",
    doctor_svc.sections.Service.Type == "oneshot",
    doctor_svc.sections.Service.User == "brittonr",
    doctor_svc.sections.Service.Environment
      == [
        "HOME=/home/brittonr",
        "PATH=/etc/profiles/per-user/brittonr/bin:/run/current-system/sw/bin",
        "XDG_RUNTIME_DIR=/run/user/%U",
      ],
    !(std.record.has_field "LoadCredential" doctor_svc.sections.Service),
    doctor_svc.sections.Service.ExecStart == "/run/current-system/sw/bin/mantle home doctor --json",

    doctor_tmr.sections.Timer.OnBootSec == "5m",
    doctor_tmr.sections.Timer.OnUnitActiveSec == "6h",
    doctor_tmr.sections.Timer.Persistent == "true",
    doctor_tmr.wanted_by == ["timers.target"],

    # 4. Variant rendering (`adopt_existing = false`, `skip_hooks = false`, `skip_credentials`, `after_units`,
    #    `aspen_vault_iroh_addr`, `aspen_vault_iroh_key_file`, `enable_doctor_timer = false`, `extra_system_packages`, custom user)
    no_adopt_host.units."mantle-home-brittonr.service".sections.Service.ExecStart
      == "/run/current-system/sw/bin/mantle home apply --skip-hooks --json /etc/onix-desktop/home-manifest.json",
    !(std.string.contains "--adopt" no_adopt_host.units."mantle-home-brittonr.service".sections.Service.ExecStart),

    hooks_enabled_host.units."mantle-home-brittonr.service".sections.Service.ExecStart
      == "/run/current-system/sw/bin/mantle home apply --adopt --json /etc/onix-desktop/home-manifest.json",
    !(std.string.contains "--skip-hooks" hooks_enabled_host.units."mantle-home-brittonr.service".sections.Service.ExecStart),

    std.record.fields no_doctor_host.units == ["mantle-home-brittonr.service"],
    !(std.record.has_field "mantle-home-doctor-brittonr.service" no_doctor_host.units),
    !(std.record.has_field "mantle-home-doctor-brittonr.timer" no_doctor_host.units),

    extra_pkgs_unresolved.host.packages
      == [mock_mantle_pkgs."mantle-bin", "__onix_package:gawk", "__onix_package:ripgrep"],
    extra_pkgs_resolved_host.packages
      == [mock_mantle_pkgs."mantle-bin", mock_store "gawk"],

    custom_user_host.units."mantle-home-alice.service".sections.Unit.After
      == [
        "local-fs.target",
        "aspen-vault.service",
        "home-manager-profile-alice.service",
        "home-manager-alice.service",
      ],
    custom_user_host.units."mantle-home-alice.service".sections.Service.User == "alice",
    custom_user_host.units."mantle-home-alice.service".sections.Service.Environment
      == [
        "HOME=/home/alice",
        "PATH=/etc/profiles/per-user/alice/bin:/run/current-system/sw/bin",
        "ASPEN_VAULT_IROH_TRANSPORT_JSON=/etc/aspen-vault/custom-iroh.json",
        "ASPEN_VAULT_IROH_ADDR=iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@[::1]:8444",
      ],
    custom_user_host.units."mantle-home-alice.service".sections.Service.LoadCredential
      == ["iroh-key:/var/lib/aspen-vault/alice-iroh.key"],
    custom_user_host.units."mantle-home-alice.service".sections.Service.ReadOnlyPaths
      == ["/var/lib/aspen-vault/alice-iroh.key"],
    custom_user_host.units."mantle-home-alice.service".sections.Service.ExecStart
      == "/mantle/store/abc123-mantle/bin/mantle home apply --skip-credentials --json /etc/mantle/alice-home.json",
    custom_user_host.units."mantle-home-alice.service".sections.Unit.RequiresMountsFor
      == "/home/alice /home/alice/.config /home/alice/.local/state /home/alice/.cache /home/alice/.claude /home/alice/.gemini /home/alice/.omp /nix/store /mantle/store /mnt/data",
    custom_user_host.units."mantle-home-doctor-alice.service".sections.Unit.After
      == ["mantle-home-alice.service"],
    custom_user_host.units."mantle-home-doctor-alice.service".sections.Unit.RequiresMountsFor
      == "/home/alice /home/alice/.config /home/alice/.local/state /home/alice/.cache /home/alice/.claude /home/alice/.gemini /home/alice/.omp /nix/store /mantle/store /mnt/data",
    custom_user_host.units."mantle-home-doctor-alice.service".sections.Service.Environment
      == [
        "HOME=/home/alice",
        "PATH=/etc/profiles/per-user/alice/bin:/run/current-system/sw/bin",
        "XDG_RUNTIME_DIR=/run/user/%U",
        "ASPEN_VAULT_IROH_TRANSPORT_JSON=/etc/aspen-vault/custom-iroh.json",
        "ASPEN_VAULT_IROH_ADDR=iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@[::1]:8444",
      ],
    custom_user_host.units."mantle-home-doctor-alice.service".sections.Service.LoadCredential
      == ["iroh-key:/var/lib/aspen-vault/alice-iroh.key"],
    custom_user_host.units."mantle-home-doctor-alice.service".sections.Service.ReadOnlyPaths
      == ["/var/lib/aspen-vault/alice-iroh.key"],
    custom_user_host.units."mantle-home-doctor-alice.service".sections.Service.ExecStart
      == "/mantle/store/abc123-mantle/bin/mantle home doctor --json",
    custom_user_host.units."mantle-home-doctor-alice.timer".sections.Timer.OnUnitActiveSec == "30min",

    # 5. Positive settings validation across all supported duration suffixes, Iroh endpoints, after_units & store paths
    onix.testing.assert_ok (validate_settings plain_cfg),
    onix.testing.assert_ok (validate_settings (plain_cfg & { doctor_interval | force = "30s" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { doctor_interval | force = "45sec" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { doctor_interval | force = "10m" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { doctor_interval | force = "15min" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { doctor_interval | force = "6h" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { doctor_interval | force = "12hr" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { doctor_interval | force = "1d" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { aspen_vault_iroh_addr = "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { aspen_vault_iroh_addr = "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@[::1]:65535" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { aspen_vault_iroh_key_file = "/var/lib/aspen-vault/client.key" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { skip_credentials | force = true })),
    onix.testing.assert_ok (
      validate_settings (
        plain_cfg
        & {
          after_units | force = [
            "home-manager-profile-brittonr.service",
            "home-manager-brittonr.service",
            "network-online.target",
            "home-brittonr.mount",
            "onix-creds-agent.socket",
            "watch.path",
            "tick.timer",
          ],
        }
      )
    ),
    onix.testing.assert_ok (validate_settings (plain_cfg & { mantle_bin | force = "/mantle/store/abc-mantle/bin/mantle" })),
    onix.testing.assert_ok (validate_settings (plain_cfg & { mantle_bin | force = "/nix/store/63ihc2d5cl19sg3rpdr9rxnkxx8fh6l2-mantle-9c142f6f5-x86_64/bin/mantle" })),

    # 5b. CredentialSpec positive & negative validation (`aspen-vault-iroh`, `shared` / `machine:<host>`)
    onix.testing.assert_ok (validate_cred valid_cred),
    onix.testing.assert_ok (validate_cred (valid_cred & { scope | force = "shared" })),
    onix.testing.assert_ok (validate_cred (std.record.remove "runtime_rel_path" valid_cred)),
    onix.testing.assert_error_contains (validate_cred (valid_cred & { provider | force = "aspen-vault-socket" })) "aspen-vault-iroh",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { provider | force = "http://127.0.0.1:8443" })) "aspen-vault-iroh",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { scope | force = "user" })) "scope",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { scope | force = "machine:../evil" })) "scope",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { scope | force = "fleet:http" })) "scope",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { artifact | force = "bad/artifact" })) "artifact",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { file | force = ".local/share/onix/credentials/swarm-news.key" })) "file",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { file | force = "../secret.key" })) "file",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { unit | force = "bad/unit.service" })) "unit",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { unit | force = "foo:bar.service" })) "unit",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { runtime_rel_path | force = "/etc/shadow" })) "runtime_rel_path",
    onix.testing.assert_error_contains (validate_cred (valid_cred & { runtime_rel_path | force = "../escape" })) "runtime_rel_path",
    onix.testing.assert_ok (
      validate_cred (
        valid_cred
        & {
          runtime_rel_path | force = std.array.generate (fun _ => "d") 32 |> std.string.join "/",
        }
      )
    ),
    onix.testing.assert_error_contains
      (
        validate_cred (
          valid_cred
          & {
            runtime_rel_path | force = std.array.generate (fun _ => "d") 33 |> std.string.join "/",
          }
        )
      )
      "runtime_rel_path",
    onix.testing.assert_error_contains
      (
        validate_cred (
          valid_cred
          & {
            runtime_rel_path | force =
              "%{std.array.generate (fun _ => "a") 512 |> std.string.join ""}/%{std.array.generate (fun _ => "b") 512 |> std.string.join ""}",
          }
        )
      )
      "runtime_rel_path",

    # 5c. enabled_user_units positive & negative validation (matching mantle-home-core)
    onix.testing.assert_ok (
      validate_enabled
        sample_user_units
        {
          "noctalia-niri-sync.path" = ["default.target"],
          "onix-theme-seed.service" = ["graphical-session-pre.target"],
        }
    ),
    onix.testing.assert_ok (
      validate_enabled
        (
          sample_user_units
          & {
            "yubikey-agent.socket" = "[Unit]\nDescription=YubiKey Socket\n",
            "tray.target" = "[Unit]\nDescription=Tray Target\n",
          }
        )
        {
          "yubikey-agent.socket" = ["sockets.target"],
          "tray.target" = ["graphical-session.target"],
        }
    ),
    onix.testing.assert_error_contains
      (
        validate_enabled
          (sample_user_units & { "mnt-data.mount" = "[Unit]\nDescription=mount\n" })
          {}
      )
      "invalid user unit name",
    onix.testing.assert_error_contains
      (
        validate_enabled
          (sample_user_units & { "foo:bar.socket" = "[Unit]\nDescription=colon\n" })
          {}
      )
      "invalid user unit name",
    onix.testing.assert_error_contains
      (
        validate_enabled
          (sample_user_units & { "bad..unit.target" = "[Unit]\nDescription=traversal\n" })
          {}
      )
      "invalid user unit name",
    onix.testing.assert_ok (
      validate_enabled
        sample_user_units
        {
          "noctalia-niri-sync.path" = [
            "t1.target",
            "t2.target",
            "t3.target",
            "t4.target",
            "t5.target",
            "t6.target",
            "t7.target",
            "t8.target",
          ],
        }
    ),
    onix.testing.assert_error_contains
      (validate_enabled sample_user_units { "undeclared.service" = ["default.target"] })
      "declared in user_units",
    onix.testing.assert_error_contains
      (validate_enabled sample_user_units { "noctalia-niri-sync.path" = [] })
      "non-empty",
    onix.testing.assert_error_contains
      (
        validate_enabled
          sample_user_units
          {
            "noctalia-niri-sync.path" = [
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
          }
      )
      "maximum of 8",
    onix.testing.assert_error_contains
      (validate_enabled sample_user_units { "noctalia-niri-sync.path" = ["bad..name.target"] })
      "invalid target",
    onix.testing.assert_error_contains
      (validate_enabled sample_user_units { "noctalia-niri-sync.path" = ["bad:name.target"] })
      "invalid target",
    onix.testing.assert_error_contains
      (validate_enabled sample_user_units { "noctalia-niri-sync.path" = ["graphical-session.service"] })
      "invalid target",
    onix.testing.assert_error_contains
      (validate_enabled sample_user_units { "noctalia-niri-sync.path" = ["default.target", "default.target"] })
      "duplicate target",
    onix.testing.assert_ok (
      validate_enabled_with_files
        sample_user_units
        { ".config/onix/test.json" = { mode = "immutable", content = "{}" } }
        { "noctalia-niri-sync.path" = ["default.target"] }
    ),
    onix.testing.assert_error_contains
      (
        validate_enabled_with_files
          sample_user_units
          { ".config/systemd/user/default.target.wants/noctalia-niri-sync.path" = { mode = "immutable", content = "x" } }
          { "noctalia-niri-sync.path" = ["default.target"] }
      )
      "overlaps enabled_user_units wants symlink",
    onix.testing.assert_error_contains
      (
        validate_enabled_with_files
          sample_user_units
          { ".config/systemd/user/default.target.wants" = { mode = "immutable", content = "x" } }
          { "noctalia-niri-sync.path" = ["default.target"] }
      )
      "overlaps parent/child of enabled_user_units wants symlink",

    # 5d. Audit #677 LOW-A: .local/share/mantle-home/profile overlap parity when packages is non-empty
    onix.testing.assert_ok (
      validate_packages_with_files
        []
        { ".local/share/mantle-home/profile" = { mode = "immutable", content = "allowed when packages empty" } }
    ),
    onix.testing.assert_ok (
      validate_packages_with_files
        ["/mantle/store/aaa-niri"]
        { ".config/onix/test.json" = { mode = "immutable", content = "{}" } }
    ),
    onix.testing.assert_error_contains
      (
        validate_packages_with_files
          ["/mantle/store/aaa-niri"]
          { ".local/share/mantle-home/profile" = { mode = "immutable", content = "clash" } }
      )
      "overlaps managed packages profile",
    onix.testing.assert_error_contains
      (
        validate_packages_with_files
          [{ name = "niri", store_path = "/mantle/store/aaa-niri" }]
          { ".local/share/mantle-home" = { mode = "immutable", content = "parent clash" } }
      )
      "overlaps parent/child of managed packages profile",
    onix.testing.assert_error_contains
      (
        validate_packages_with_files
          [{ name = "niri", store_path = "/nix/store/aaa-niri" }]
          { ".local/share/mantle-home/profile/bin/niri" = { mode = "immutable", content = "child clash" } }
      )
      "overlaps parent/child of managed packages profile",
    onix.testing.assert_error_contains
      (
        validate_manifest_overlaps {
          packages = ["/mantle/store/aaa-niri"],
          files = { ".local/share/mantle-home/profile" = { mode = "immutable", content = "clash" } },
          user_units = sample_user_units,
          enabled_user_units = { "noctalia-niri-sync.path" = ["default.target"] },
        }
      )
      "overlaps managed packages profile",

    # 6. Fail-closed negative validation tests
    # 6a. username
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { username | force = "root" })) "root forbidden",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { username | force = "" })) "username",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { username | force = "../evil" })) "username",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { username | force = "BrittonR" })) "username",

    # 6b. manifest_path (including systemd special chars %, $, ", ')
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/etc/onix-desktop/../shadow" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "etc/onix-desktop/home-manifest.json" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/tmp/home-manifest.json" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/var/tmp/home-manifest.json" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/run/secrets/home-manifest.json" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/etc/onix-desktop/home\nmanifest.json" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/etc/onix-desktop/home.json/" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/etc/onix-desktop/%n.json" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/etc/onix-desktop/$HOME.json" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/etc/onix-desktop/\"quoted\".json" })) "manifest_path",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { manifest_path | force = "/etc/onix-desktop/'quoted'.json" })) "manifest_path",

    # 6c. mantle_bin (including systemd special chars %, $, ", ')
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/nix" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/nix-store" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/usr/bin/nixos-rebuild" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/home-manager" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/bin/bash" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/bin/sh" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/usr/bin/python3" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/../bin/mantle" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/tmp/mantle" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/var/tmp/mantle" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/nix/store/00000000000000000000000000000000-nix-2.24/bin/mantle" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "mantle" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/%n" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/$BIN" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/\"mantle\"" })) "mantle_bin",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/'mantle'" })) "mantle_bin",

    # 6d. extra_mounts (including systemd special chars %, $, ", ')
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_mounts | force = ["home/brittonr"] })) "extra_mounts",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_mounts | force = ["/home/../etc"] })) "extra_mounts",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_mounts | force = ["/home/brittonr/my dir"] })) "extra_mounts",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_mounts | force = ["/run/secrets"] })) "extra_mounts",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_mounts | force = ["/home/%u"] })) "extra_mounts",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_mounts | force = ["/home/$USER"] })) "extra_mounts",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_mounts | force = ["/home/\"brittonr\""] })) "extra_mounts",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_mounts | force = ["/home/'brittonr'"] })) "extra_mounts",

    # 6e. doctor_interval
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { doctor_interval | force = "1w" })) "doctor_interval",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { doctor_interval | force = "0h" })) "doctor_interval",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { doctor_interval | force = "-5m" })) "doctor_interval",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { doctor_interval | force = "6hours" })) "doctor_interval",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { doctor_interval | force = "" })) "doctor_interval",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { doctor_interval | force = "daily" })) "doctor_interval",

    # 6f. Iroh vault transport, addr, key_file, and after_units (strictly Iroh — HTTP forbidden!)
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_url = "http://127.0.0.1:8443" })) "aspen_vault_url",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_addr = "http://127.0.0.1:8443" })) "aspen_vault_iroh_addr",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_addr = "https://127.0.0.1:8443" })) "aspen_vault_iroh_addr",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_addr = "iroh://shortid@192.168.1.132:8444" })) "aspen_vault_iroh_addr",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_addr = "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:0" })) "aspen_vault_iroh_addr",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_addr = "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:70000" })) "aspen_vault_iroh_addr",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_addr = "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@localhost:8444" })) "aspen_vault_iroh_addr",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_transport_json | force = "/tmp/iroh.json" })) "aspen_vault_iroh_transport_json",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_transport_json | force = "/etc/../iroh.json" })) "aspen_vault_iroh_transport_json",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_key_file = "/tmp/key" })) "aspen_vault_iroh_key_file",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_key_file = "/run/secrets/key" })) "aspen_vault_iroh_key_file",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_key_file = "/nix/store" })) "aspen_vault_iroh_key_file",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_key_file = "/nix/store/00000000000000000000000000000000-secret/iroh.key" })) "aspen_vault_iroh_key_file",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_key_file = "/mantle/store" })) "aspen_vault_iroh_key_file",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { aspen_vault_iroh_key_file = "/mantle/store/00000000000000000000000000000000-secret/iroh.key" })) "aspen_vault_iroh_key_file",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { after_units | force = ["bad-unit"] })) "after_units",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { after_units | force = ["../evil.service"] })) "after_units",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { after_units | force = ["foo bar.service"] })) "after_units",

    # 6g. extra_system_packages
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_system_packages | force = ["nix"] })) "extra_system_packages",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_system_packages | force = ["nix-store"] })) "extra_system_packages",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_system_packages | force = ["nix-eval-jobs"] })) "extra_system_packages",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_system_packages | force = ["home-manager"] })) "extra_system_packages",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_system_packages | force = ["../gawk"] })) "extra_system_packages",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { extra_system_packages | force = ["bad/pkg"] })) "extra_system_packages",

    # 6g. inline secrets forbidden
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { token = "inline-secret" })) "inline secret",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { password = "inline-password" })) "inline secret",

    # 7. Shadow-safe `onix-desktop` wiring in `aspen3-inventory.ncl` & conflict-free merge
    std.record.has_field "onix-desktop" aspen3_inv.instances,
    aspen3_desktop_inst.service == "onix-desktop",
    aspen3_desktop_inst.roles.host.machines == ["aspen3"],
    aspen3_desktop_inst.roles.host.settings.session_user == "brittonr",
    aspen3_desktop_inst.roles.host.settings.host_profile == "aspen3",
    aspen3_desktop_inst.roles.host.settings.default_pack == "op-1-field",
    aspen3_desktop_inst.roles.host.settings.enable_noctalia_sync == false,
    aspen3_desktop_inst.roles.host.settings.enable_theme_seed == false,
    std.record.fields aspen3_desktop_host.user_units == [],
    std.record.has_field "onix/cockpit-manifest.json" aspen3_desktop_host.files,
    std.record.has_field "onix/niri-keybinds.json" aspen3_desktop_host.files,
    std.record.has_field "onix/design-tokens.json" aspen3_desktop_host.files,
    std.record.has_field "onix-desktop/home-manifest.json" aspen3_desktop_host.files,
    aspen3_desktop_tokens.defaultPack == "op-1-field",
    aspen3_desktop_home.schema == "mantle.home-manifest.v1",
    aspen3_desktop_home.user == "brittonr",
    aspen3_desktop_home.credentials.swarm_news_key.scope == "machine:brittonr-aspen3",
    aspen3_desktop_home.credentials.kiln_client_token.scope == "machine:brittonr-aspen3",
    onix.testing.assert_ok (onix_desktop_mod._validate_home_manifest aspen3_desktop_home),
    aspen3_desktop_placeholder_home.packages
      == [
        { name = "niri", store_path = "__onix_package:niri" },
        { name = "nushell", store_path = "__onix_package:nushell" },
        { name = "jq", store_path = "__onix_package:jq" },
      ],
    onix.testing.assert_error_contains
      (onix_desktop_mod._validate_home_manifest aspen3_desktop_placeholder_home)
      "invalid store_path",
    onix_desktop_mod.interface.packages
      |> std.array.all (fun pkg => std.record.has_field pkg aspen3_lock.packages),
    credentials.assert_zero_clan_vars aspen3_desktop_res.output,

    # 8. Conflict-free merge & boot ordering across `greetd-niri`, `hm-aspen3`, shadow `onix-desktop`, and `mantle-home-aspen3`
    !(std.record.has_field "aspen_vault_url" aspen3_mantle_inst.roles.host.settings),
    !(std.record.has_field "aspen_vault_iroh_transport_json" aspen3_mantle_inst.roles.host.settings),
    !(std.string.contains "ASPEN_VAULT_IROH_TRANSPORT_JSON" aspen3_units_json),
    aspen3_mantle_inst.roles.host.settings.skip_credentials == true,
    aspen3_mantle_inst.roles.host.settings.enable_session_service == true,
    aspen3_mantle_inst.roles.host.settings.session_skip_credentials == true,
    std.record.has_field "mantle-home-session-brittonr.service" aspen3_mantle_host.user_units,
    aspen3_mantle_host.user_units."mantle-home-session-brittonr.service".sections.Unit.ConditionUser == "brittonr",
    aspen3_mantle_host.user_units."mantle-home-session-brittonr.service".sections.Unit.PartOf == "graphical-session-pre.target",
    aspen3_mantle_host.user_units."mantle-home-session-brittonr.service".sections.Unit.Before == "graphical-session.target",
    aspen3_mantle_host.user_units."mantle-home-session-brittonr.service".wanted_by == ["graphical-session-pre.target"],
    aspen3_mantle_host.user_units."mantle-home-session-brittonr.service".sections.Service.Environment
      == [
        "PATH=/home/brittonr/.local/share/mantle-home/profile/bin:/etc/profiles/per-user/brittonr/bin:/run/current-system/sw/bin",
      ],
    aspen3_mantle_host.user_units."mantle-home-session-brittonr.service".sections.Service.ExecStart
      == "/run/current-system/sw/bin/mantle home apply --adopt --skip-credentials --json /etc/onix-desktop/home-manifest.json",
    (
      eval_mantle_home
        { enable_session_service | force = true, session_skip_credentials | force = false }
        mock_mantle_pkgs
    ).host.user_units."mantle-home-session-brittonr.service".sections.Service.ExecStart
      == "/run/current-system/sw/bin/mantle home apply --adopt --json /etc/onix-desktop/home-manifest.json",
    (
      let multi_user_merged =
        onix.host.merge [
          mock_host_base,
          aspen3_mantle_host,
          (
            eval_mantle_home
              { username | force = "alice", enable_session_service | force = true }
              mock_mantle_pkgs
          ).host,
        ]
      in
      std.record.has_field "mantle-home-session-brittonr.service" multi_user_merged.user_units
      && std.record.has_field "mantle-home-session-alice.service" multi_user_merged.user_units
    ),
    std.record.has_field "mantle-home-session-brittonr.service" merged_shadow_desktop.user_units,
    onix.testing.assert_ok (validate_settings (plain_cfg & { enable_session_service = true, session_skip_credentials = true, mantle_bin | force = "/mantle/store/00000000000000000000000000000000-mantle-bin/bin/mantle" })),
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { enable_session_service = "yes" })) "enable_session_service",
    onix.testing.assert_error_contains (validate_settings (plain_cfg & { session_skip_credentials = "no" })) "session_skip_credentials",
    aspen3_apply_unit.sections.Unit.After
      == [
        "local-fs.target",
        "aspen-vault.service",
        "home-manager-profile-brittonr.service",
        "home-manager-brittonr.service",
      ],
    std.string.contains "--skip-credentials" aspen3_apply_unit.sections.Service.ExecStart,
    std.record.has_field "greetd.service" merged_shadow_desktop.units,
    std.record.has_field "home-manager-brittonr.service" merged_shadow_desktop.units,
    std.record.has_field "mantle-home-brittonr.service" merged_shadow_desktop.units,
    std.record.has_field "mantle-home-doctor-brittonr.service" merged_shadow_desktop.units,
    std.record.has_field "mantle-home-doctor-brittonr.timer" merged_shadow_desktop.units,
    std.record.has_field "onix/cockpit-manifest.json" merged_shadow_desktop.files,
    std.record.has_field "onix/niri-keybinds.json" merged_shadow_desktop.files,
    std.record.has_field "onix/design-tokens.json" merged_shadow_desktop.files,
    std.record.has_field "onix-desktop/home-manifest.json" merged_shadow_desktop.files,
    std.record.has_field "onix-desktop/bin/onix-theme-broadcast.nu" merged_shadow_desktop.files,
    std.record.has_field "onix-desktop/bin/onix-omni.nu" merged_shadow_desktop.files,
    !(std.record.has_field ".config/onix/cockpit-manifest.json" aspen3_desktop_home.files),
    !(std.record.has_field ".config/onix/niri-keybinds.json" aspen3_desktop_home.files),
    std.record.has_field ".config/onix/mantle-cockpit-manifest.json" aspen3_desktop_home.files,
    std.record.has_field ".config/onix/mantle-niri-keybinds.json" aspen3_desktop_home.files,

    # 9. Systemd user unit drop-in parity (.config/systemd/user/<valid-unit>.d/<valid-name>.conf)
    onix.testing.assert_ok (validate_dropin_path ".config/systemd/user/graphical-session.target.d/50-ssh-clipboard.conf"),
    onix.testing.assert_ok (validate_dropin_path ".config/systemd/user/ssh-clipboard.service.d/50-onix-session.conf"),
    onix.testing.assert_ok (validate_dropin_path ".config/systemd/user/yubikey-agent.socket.d/10-override.conf"),
    onix.testing.assert_ok (
      validate_manifest_overlaps {
        packages = [],
        files = {
          ".config/systemd/user/graphical-session.target.d/50-ssh-clipboard.conf" = {
            mode = "immutable",
            content = "[Unit]\nWants=ssh-clipboard.service\n",
          },
          ".config/systemd/user/ssh-clipboard.service.d/50-onix-session.conf" = {
            mode = "immutable",
            content = "[Service]\nEnvironment=WAYLAND_DISPLAY=wayland-1\n",
          },
        },
        user_units = sample_user_units,
        enabled_user_units = { "noctalia-niri-sync.path" = ["default.target"] },
      }
    ),
    onix.testing.assert_ok (
      onix_desktop_mod._validate_home_manifest (
        aspen3_desktop_home
        & {
          files =
            aspen3_desktop_home.files
            & {
              ".config/systemd/user/graphical-session.target.d/50-ssh-clipboard.conf" = {
                mode = "immutable",
                content = "[Unit]\nWants=ssh-clipboard.service\n",
              },
              ".config/systemd/user/ssh-clipboard.service.d/50-onix-session.conf" = {
                mode = "immutable",
                content = "[Service]\nEnvironment=WAYLAND_DISPLAY=wayland-1\n",
              },
            },
        }
      )
    ),
    onix.testing.assert_error_contains
      (validate_dropin_path ".config/systemd/user/mnt-data.mount.d/50-bad.conf")
      "invalid systemd user unit drop-in path",
    onix.testing.assert_error_contains
      (validate_dropin_path ".config/systemd/user/ssh-clipboard.service.d/nested/50.conf")
      "invalid systemd user unit drop-in path",
    onix.testing.assert_error_contains
      (validate_dropin_path ".config/systemd/user/ssh-clipboard.service.d/50-bad.sh")
      "invalid systemd user unit drop-in path",
    onix.testing.assert_error_contains
      (validate_dropin_path ".config/systemd/user/ssh-clipboard.service.d/.hidden.conf")
      "invalid systemd user unit drop-in path",
    onix.testing.assert_error_contains
      (validate_dropin_path ".config/systemd/user/ssh-clipboard.service.d/50..bad.conf")
      "invalid systemd user unit drop-in path",
    onix.testing.assert_error_contains
      (validate_dropin_path ".config/systemd/user/../evil.service.d/50.conf")
      "invalid systemd user unit drop-in path",
    onix.testing.assert_error_contains
      (validate_dropin_path ".config/systemd/user/foo:bar.service.d/50.conf")
      "invalid systemd user unit drop-in path",
    onix.testing.assert_error_contains
      (
        validate_files_dropins {
          ".config/systemd/user/ssh-clipboard.service.d" = { mode = "immutable", content = "dir" },
        }
      )
      "invalid systemd user unit drop-in path",
    onix.testing.assert_error_contains
      (
        onix_desktop_mod._validate_home_manifest (
          aspen3_desktop_home
          & {
            files =
              aspen3_desktop_home.files
              & {
                ".config/systemd/user/bad.mount.d/50.conf" = {
                  mode = "immutable",
                  content = "[Unit]\n",
                },
              },
          }
        )
      )
      "invalid systemd user unit drop-in path",
  ]
  |> std.test.assert_all
