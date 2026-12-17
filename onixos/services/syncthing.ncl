# Native Zero-Nix OnixOS `systemd-host` Syncthing Peer Service.
#
# Parity target: modules/syncthing/default.nix + modules/syncthing/schema.ncl
#
# Reusable across `britton-desktop`, `aspen3`, and any other OnixOS peer host.
# Supports both system-level (`mode = "system"`, default matching NixOS
# `services.syncthing`) and per-user (`mode = "user"`, emitted under
# `user_units`) systemd supervision, plus optional firewall opening for
# sync (`22000` TCP/UDP) and local discovery (`21027` UDP).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let is_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r]*$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[ \\t\\r\\n'\"].*" v)
  in
  let is_gui_address = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9._:\\[\\]-]+:[0-9]+$" v
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let GuiAddress = std.contract.from_predicate is_gui_address in

  let _validate_settings_impl = fun cfg =>
    if cfg.mode != "system" && cfg.mode != "user" then
      'Error { message = "syncthing: mode must be 'system' or 'user'" }
    else if !(is_gui_address cfg.gui_address) then
      'Error { message = "syncthing: gui_address must be of the form host:port" }
    else if cfg.listen_port == cfg.discovery_port then
      'Error { message = "syncthing: listen_port and discovery_port must be distinct" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/syncthing",
        description = "Zero-Nix native OnixOS Syncthing continuous file synchronization daemon (system or user systemd unit) with sync/discovery firewall rules.",
        categories = ["sync", "storage", "networking"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host Syncthing unit (system or user) and firewall ports.",
          },
        ],
      },
      packages = ["syncthing"],
      roles.host =
        {
          mode
            | doc "Unit placement mode: 'system' (system-level syncthing.service running as user/group) or 'user' (systemd user unit)."
            | SafeToken
            | default
            = "system",
          user
            | doc "Account running Syncthing in system mode."
            | onix.UnixName
            | default
            = "brittonr",
          group
            | doc "Group running Syncthing in system mode."
            | onix.UnixName
            | default
            = "users",
          data_dir
            | doc "Syncthing base data directory (home/sync root)."
            | AbsolutePath
            | default
            = "/home/brittonr",
          config_dir
            | doc "Optional explicit Syncthing config directory (defaults to <data_dir>/.config/syncthing when empty)."
            | String
            | default
            = "",
          gui_address
            | doc "Address:port bound by the Syncthing web GUI (loopback by default)."
            | GuiAddress
            | default
            = "127.0.0.1:8384",
          listen_port
            | doc "TCP/UDP sync protocol listen port."
            | onix.Port
            | default
            = 22000,
          discovery_port
            | doc "UDP local discovery broadcast port."
            | onix.Port
            | default
            = 21027,
          open_firewall
            | doc "Open listen_port (TCP/UDP) and discovery_port (UDP) in the host firewall."
            | Bool
            | default
            = true,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let resolved_config_dir =
        if cfg.config_dir != "" then cfg.config_dir else "%{cfg.data_dir}/.config/syncthing"
      in
      let resolved_state_dir = "%{cfg.data_dir}/.local/state/syncthing" in
      let exec_cmd =
        "%{p.syncthing}/bin/syncthing serve --no-browser --no-restart --no-upgrade --gui-address=%{cfg.gui_address} --config=%{resolved_config_dir} --data=%{resolved_state_dir}"
      in
      let system_units =
        if cfg.mode == "system" then
          {
            "syncthing.service" = {
              sections = {
                Unit = {
                  Description = "Syncthing continuous file synchronization daemon",
                  Documentation = "man:syncthing(1)",
                  After = "network-online.target",
                  Wants = "network-online.target",
                },
                Service = {
                  Type = "simple",
                  User = cfg.user,
                  Group = cfg.group,
                  Environment = [
                    "HOME=%{cfg.data_dir}",
                    "STNORESTART=1",
                    "STNOUPGRADE=1",
                  ],
                  ExecStart = exec_cmd,
                  Restart = "on-failure",
                  RestartSec = "5s",
                  SuccessExitStatus = "3 4",
                  RestartForceExitStatus = "3 4",
                  LockPersonality = "true",
                  MemoryDenyWriteExecute = "true",
                  NoNewPrivileges = "true",
                  PrivateDevices = "true",
                  PrivateTmp = "true",
                  ProtectClock = "true",
                  ProtectControlGroups = "true",
                  ProtectHostname = "true",
                  ProtectKernelLogs = "true",
                  ProtectKernelModules = "true",
                  ProtectKernelTunables = "true",
                  ProtectSystem = "full",
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  RestrictSUIDSGID = "true",
                  SystemCallArchitectures = "native",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let user_unit_map =
        if cfg.mode == "user" then
          {
            "syncthing.service" = {
              sections = {
                Unit = {
                  Description = "Syncthing continuous file synchronization daemon (user)",
                  Documentation = "man:syncthing(1)",
                  After = "network.target",
                },
                Service = {
                  Type = "simple",
                  Environment = [
                    "STNORESTART=1",
                    "STNOUPGRADE=1",
                  ],
                  ExecStart = "%{p.syncthing}/bin/syncthing serve --no-browser --no-restart --no-upgrade --gui-address=%{cfg.gui_address}",
                  Restart = "on-failure",
                  RestartSec = "5s",
                  SuccessExitStatus = "3 4",
                  RestartForceExitStatus = "3 4",
                },
              },
              wanted_by = ["default.target"],
            },
          }
        else
          {}
      in

      {
        output.host = {
          packages = [p.syncthing],
          tmpfiles =
            if cfg.mode == "system" then
              [
                "d %{resolved_config_dir} 0700 %{cfg.user} %{cfg.group} -",
                "d %{resolved_state_dir} 0700 %{cfg.user} %{cfg.group} -",
              ]
            else
              [],
          firewall =
            if cfg.open_firewall then
              {
                allowed_tcp_ports = [cfg.listen_port],
                allowed_udp_ports = [cfg.listen_port, cfg.discovery_port],
              }
            else
              {},
          units = system_units,
          user_units = user_unit_map,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        syncthing = "/nix/store/00000000000000000000000000000000-syncthing",
      }
      in
      let sys_out =
        (
          impl (
            onix.testing.mock_args {
              service = "syncthing",
              role_name = 'host,
              instance_name = "syncthing",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let usr_out =
        (
          impl (
            onix.testing.mock_args {
              service = "syncthing",
              role_name = 'host,
              instance_name = "syncthing",
              machine_name = "aspen3",
              settings = defaults & { mode | force = "user" },
              packages = mock_packages,
            }
          )
        ).output
      in
      let sys = sys_out.host | onix.host.HostOutput in
      let usr = usr_out.host | onix.host.HostOutput in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sys_out,
        credentials.assert_zero_clan_vars sys_out,
        credentials.assert_zero_clan_vars usr_out,

        # System mode
        sys.units."syncthing.service".sections.Service.User == "brittonr",
        std.string.contains "--gui-address=127.0.0.1:8384" sys.units."syncthing.service".sections.Service.ExecStart,
        sys.firewall.allowed_tcp_ports == [22000],
        sys.firewall.allowed_udp_ports == [22000, 21027],

        # User mode
        !(std.record.has_field "syncthing.service" usr.units),
        std.record.has_field "syncthing.service" usr.user_units,
        usr.user_units."syncthing.service".wanted_by == ["default.target"],

        # Negative contract tests
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mode | force = "daemon" }))
          "mode must be 'system' or 'user'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { listen_port | force = 21027, discovery_port | force = 21027 }))
          "must be distinct",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
