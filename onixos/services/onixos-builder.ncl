# Declarative self-hosting OnixOS + Mantle builder service module for native
# OnixOS systemd-host machines (`aspen2`, `aspen1`, etc.).
#
# Installs `onix`, `nickel`, and `git` into `/run/current-system/sw/bin` (paired
# with `mantle`, `bwrap`, and setuid `fusermount3` from `mantle-fleet.ncl`),
# provisions a durable `/var/lib/onixos-builder` workspace via tmpfiles, and
# exports `ONIXOS_BUILDER_ROOT`, `SNIX_BUILD_BWRAP`, and
# `SNIX_BUILD_SANDBOX_SHELL` so `mantle doctor --profile build`, `mantle build`,
# and `onix build` succeed with zero `~/.local/bin` hacks or extra env vars.
fun onix =>
  let is_safe_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r\\t ]+$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_unix_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let SafeAbsolutePath =
    std.contract.from_predicate is_safe_absolute_path
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let _validate_settings_impl = fun cfg =>
    let has_state_dir = std.record.has_field "mantle_state_dir" cfg in
    let has_cas_peers = std.record.has_field "mantle_cas_peers" cfg in
    if !(is_unix_name cfg.user) then
      'Error { message = "onixos-builder user must be a valid Unix account name" }
    else if !(is_unix_name cfg.group) then
      'Error { message = "onixos-builder group must be a valid Unix group name" }
    else if !(is_safe_absolute_path cfg.workspace_dir) then
      'Error { message = "onixos-builder workspace_dir must be a non-root absolute path without '..' segments" }
    else if !(is_safe_absolute_path cfg.bwrap_path) then
      'Error { message = "onixos-builder bwrap_path must be a non-root absolute path without '..' segments" }
    else if has_state_dir && (!(is_safe_absolute_path cfg.mantle_state_dir) || std.string.is_match "^/nix/store(/|$)" cfg.mantle_state_dir) then
      'Error { message = "onixos-builder mantle_state_dir must be a non-root absolute path outside /nix/store without '..' segments" }
    else if has_cas_peers && !(is_safe_absolute_path cfg.mantle_cas_peers) then
      'Error { message = "onixos-builder mantle_cas_peers must be a non-root absolute path without '..' segments" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/onixos-builder",
        description = "Declarative self-hosting OnixOS + Mantle builder: installs onix, nickel, and git on PATH, provisions /var/lib/onixos-builder, and exports ONIXOS_BUILDER_ROOT, SNIX_BUILD_BWRAP, SNIX_BUILD_SANDBOX_SHELL, ONIX_MANTLE_STATE_DIR, KILN_MANTLE_STATE, and MANTLE_CAS_PEERS.",
        categories = ["build", "onixos", "mantle"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native OnixOS systemd-host packages, tmpfiles workspace, and sandbox environment exports for self-hosting OnixOS + Mantle builds.",
          },
        ],
      },
      packages = [
        "busybox-static",
        "coreutils",
        "git",
        "nickel",
        "nushell",
        "onix",
      ],
      roles.host =
        {
          user
            | doc "Account owning the durable self-hosting builder workspace directory."
            | onix.UnixName
            | default
            = "brittonr",
          group
            | doc "Primary group owning the durable self-hosting builder workspace directory."
            | onix.UnixName
            | default
            = "brittonr",
          workspace_dir
            | doc "Durable directory provisioned for self-hosted OnixOS + Mantle builds."
            | SafeAbsolutePath
            | default
            = "/var/lib/onixos-builder",
          bwrap_path
            | doc "Path to the bubblewrap binary exported via SNIX_BUILD_BWRAP."
            | SafeAbsolutePath
            | default
            = "/run/current-system/sw/bin/bwrap",
          mantle_state_dir
            | doc "Canonical shared Mantle state directory exported via ONIX_MANTLE_STATE_DIR and KILN_MANTLE_STATE."
            | SafeAbsolutePath
            | default
            = "/var/lib/kiln-mantle/state",
          mantle_cas_peers
            | doc "Path to the fleet direct-LAN Iroh CAS peer manifest exported via MANTLE_CAS_PEERS."
            | SafeAbsolutePath
            | default
            = "/etc/kiln/mantle-cas-peers.json",
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let _validated =
        _validate_settings_impl cfg
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let sandbox_shell = "%{p."busybox-static"}/bin/busybox" in
      let env_vars = {
        ONIXOS_BUILDER_ROOT = cfg.workspace_dir,
        SNIX_BUILD_BWRAP = cfg.bwrap_path,
        SNIX_BUILD_SANDBOX_SHELL = sandbox_shell,
        ONIX_MANTLE_STATE_DIR = cfg.mantle_state_dir,
        KILN_MANTLE_STATE = cfg.mantle_state_dir,
        MANTLE_CAS_PEERS = cfg.mantle_cas_peers,
      }
      in
      let fish_env_lines =
        env_vars
        |> std.record.to_array
        |> std.array.map (fun entry => "set -gx %{entry.field} %{shell_arg entry.value}")
        |> std.string.join "\n"
      in
      std.seq _validated {
        output.host = {
          packages = [p.onix, p.nickel, p.git],
          tmpfiles = [
            "d %{cfg.workspace_dir} 0755 %{cfg.user} %{cfg.group} -",
          ],
          environment = env_vars,
          files = {
            "fish/conf.d/onixos-builder.fish".text =
              "# Fish does not read /etc/profile; export self-hosting OnixOS + Mantle builder settings.\n"
              ++ fish_env_lines
              ++ "\n",
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        "busybox-static" = "/nix/store/00000000000000000000000000000000-busybox-static",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        git = "/nix/store/00000000000000000000000000000000-git",
        nickel = "/nix/store/00000000000000000000000000000000-nickel",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        onix = "/nix/store/00000000000000000000000000000000-onix",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "onixos-builder",
              role_name = 'host,
              instance_name = "onixos-builder",
              machine_name = "aspen2",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let custom =
        run {
          user | force = "builder",
          group | force = "builders",
          workspace_dir | force = "/srv/onixos-builder",
        }
      in
      let fish_conf = sample.files."fish/conf.d/onixos-builder.fish".text in
      let plain_cfg = {
        user = "brittonr",
        group = "brittonr",
        workspace_dir = "/var/lib/onixos-builder",
        bwrap_path = "/run/current-system/sw/bin/bwrap",
        mantle_state_dir = "/var/lib/kiln-mantle/state",
        mantle_cas_peers = "/etc/kiln/mantle-cas-peers.json",
      }
      in
      [
        # Positive: declared packages and PATH installation (without busybox-static colliding on PATH)
        interface.packages == ["busybox-static", "coreutils", "git", "nickel", "nushell", "onix"],
        sample.packages
        == [
          "/nix/store/00000000000000000000000000000000-onix",
          "/nix/store/00000000000000000000000000000000-nickel",
          "/nix/store/00000000000000000000000000000000-git",
        ],

        # Positive: tmpfiles workspace provisioning
        sample.tmpfiles == ["d /var/lib/onixos-builder 0755 brittonr brittonr -"],
        custom.tmpfiles == ["d /srv/onixos-builder 0755 builder builders -"],

        # Positive: builder and unified Mantle state-dir / CAS peers environment exports
        sample.environment.ONIXOS_BUILDER_ROOT == "/var/lib/onixos-builder",
        sample.environment.SNIX_BUILD_BWRAP == "/run/current-system/sw/bin/bwrap",
        sample.environment.SNIX_BUILD_SANDBOX_SHELL == "/nix/store/00000000000000000000000000000000-busybox-static/bin/busybox",
        sample.environment.ONIX_MANTLE_STATE_DIR == "/var/lib/kiln-mantle/state",
        sample.environment.KILN_MANTLE_STATE == "/var/lib/kiln-mantle/state",
        sample.environment.MANTLE_CAS_PEERS == "/etc/kiln/mantle-cas-peers.json",
        custom.environment.ONIXOS_BUILDER_ROOT == "/srv/onixos-builder",

        # Positive: Fish conf.d exports and zero POSIX shell references
        std.string.contains "set -gx ONIXOS_BUILDER_ROOT /var/lib/onixos-builder" fish_conf,
        std.string.contains "set -gx SNIX_BUILD_BWRAP /run/current-system/sw/bin/bwrap" fish_conf,
        std.string.contains "set -gx SNIX_BUILD_SANDBOX_SHELL /nix/store/00000000000000000000000000000000-busybox-static/bin/busybox" fish_conf,
        std.string.contains "set -gx ONIX_MANTLE_STATE_DIR /var/lib/kiln-mantle/state" fish_conf,
        std.string.contains "set -gx KILN_MANTLE_STATE /var/lib/kiln-mantle/state" fish_conf,
        std.string.contains "set -gx MANTLE_CAS_PEERS /etc/kiln/mantle-cas-peers.json" fish_conf,
        !(std.string.contains "/bin/sh" fish_conf),
        !(std.string.contains "/bin/bash" fish_conf),

        # Positive & negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        is_safe_absolute_path "/var/lib/onixos-builder",
        !(is_safe_absolute_path "/"),
        !(is_safe_absolute_path "relative/builder"),
        !(is_safe_absolute_path "/var/lib/../etc"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { workspace_dir | force = "relative/builder" }))
          "non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { workspace_dir | force = "/" }))
          "non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { workspace_dir | force = "/var/lib/../etc" }))
          "non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bwrap_path | force = "bwrap" }))
          "bwrap_path must be a non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mantle_state_dir | force = "/nix/store/bad-state" }))
          "outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mantle_cas_peers | force = "peers.json" }))
          "mantle_cas_peers",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { user | force = "Bad User" }))
          "valid Unix account name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { group | force = "" }))
          "valid Unix group name",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
