# Strictly ZERO-NIX Native OnixOS Tern 1.0.0 remote session & post-quantum
# (Ed448+ML-DSA-44) multiplexing daemon (`tern-remote.service`).
#
# `interface.packages` contains ONLY `["tern"]` (zero `"nix"` / `"nix-store"`
# dependency) so `tern` is installed in `/run/current-system/sw/bin/tern` on
# every host and serves remote sessions over UDP (default `0.0.0.0:8376`).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let is_valid_port_str = fun port_str =>
    if !(std.is_string port_str) || !(std.string.is_match "^[1-9][0-9]{0,4}$" port_str) then
      false
    else
      let port_num = std.string.to_number port_str in
      port_num >= 1 && port_num <= 65535
  in
  let is_valid_ipv4 = fun ip =>
    let octets = std.string.split "." ip in
    std.array.length octets == 4
    && (
      octets
      |> std.array.all (fun oct =>
        std.string.is_match "^(0|[1-9][0-9]{0,2})$" oct
        && std.string.to_number oct <= 255
      )
    )
  in
  let is_valid_listen_addr = fun v =>
    if !(std.is_string v) || std.string.length v < 3 || std.string.is_match "[\\s\\n\\r]" v then
      false
    else if std.string.is_match "^[0-9.]+:[1-9][0-9]{0,4}$" v then
      let parts = std.string.split ":" v in
      let ip = std.array.at 0 parts in
      let port_str = std.array.at 1 parts in
      std.array.length parts == 2
      && is_valid_ipv4 ip
      && is_valid_port_str port_str
    else if std.string.is_match "^\\[[0-9A-Fa-f]*:[0-9A-Fa-f]*:[0-9A-Fa-f:]*\\]:[1-9][0-9]{0,4}$" v then
      let parts = std.string.split "]:" v in
      std.array.length parts == 2 && is_valid_port_str (std.array.at 1 parts)
    else
      false
  in
  let extract_socket_port = fun addr =>
    let parts = std.string.split ":" addr in
    std.string.to_number (std.array.last parts)
  in
  let is_valid_state_dir = fun v =>
    std.is_string v
    && std.string.length v > 1
    && std.string.is_match "^/[^\\s\\n\\r]+$" v
    && !(std.string.is_match "/$" v)
    && !(credentials.has_path_traversal v)
    && !(credentials.is_forbidden_secret_path v)
    && !(std.string.is_match "^/nix/store(/|$)" v)
  in
  let is_lan_interface = fun v =>
    std.is_string v
    && std.string.length v > 0
    && v != "tailscale0"
    && std.string.is_match "^[A-Za-z0-9._-]+$" v
  in
  let is_valid_relay = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match "[\\s\\n\\r]" v)
  in
  let ListenAddr =
    std.contract.custom (fun label value =>
      if is_valid_listen_addr value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid listen_addr '%{std.to_string value}': expected IP:PORT (or [IPv6]:PORT) with port in 1..=65535"
        |> std.contract.blame
    )
  in
  let StateDirPath =
    std.contract.custom (fun label value =>
      if is_valid_state_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state_dir '%{std.to_string value}': must be a non-root, non-store, traversal-free absolute path without trailing '/' or /run/secrets"
        |> std.contract.blame
    )
  in
  let LanInterface =
    std.contract.custom (fun label value =>
      if is_lan_interface value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid lan_interface '%{std.to_string value}': must be a physical LAN interface name (tailscale0 is forbidden)"
        |> std.contract.blame
    )
  in
  let RelaySpec =
    std.contract.custom (fun label value =>
      if is_valid_relay value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid relay '%{std.to_string value}': must be a non-empty relay URL or 'none' without whitespace"
        |> std.contract.blame
    )
  in
  let forbidden_secret_fields = [
    "private_key",
    "signing_key",
    "secret_key",
    "token",
    "password",
    "cookie",
  ]
  in
  let _validate_settings_impl = fun cfg =>
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let has_lan_interface = std.record.has_field "lan_interface" cfg in
    let has_relay = std.record.has_field "relay" cfg in
    if std.array.length present_forbidden > 0 then
      'Error { message = "tern-remote rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_valid_state_dir cfg.state_dir) then
      'Error { message = "tern-remote state_dir must be a non-root, non-store, traversal-free absolute path without trailing '/' or /run/secrets" }
    else if !(is_valid_listen_addr cfg.listen_addr) then
      'Error { message = "tern-remote listen_addr '%{std.to_string cfg.listen_addr}' must be IP:PORT with port in 1..=65535" }
    else if has_lan_interface && !(is_lan_interface cfg.lan_interface) then
      'Error { message = "tern-remote lan_interface must be a physical LAN interface and never tailscale0" }
    else if has_relay && !(is_valid_relay cfg.relay) then
      'Error { message = "tern-remote relay must be a non-empty relay string or 'none' without whitespace" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/tern-remote",
        description = "Strictly zero-Nix Tern 1.0.0 remote session & post-quantum (Ed448+ML-DSA-44) multiplexing daemon (tern-remote.service) with UDP firewall rule.",
        categories = ["fleet", "remote", "terminal", "tern"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Native zero-Nix OnixOS systemd-host service for Tern 1.0.0 remote session multiplexing.",
          },
        ],
      },
      packages = [
        "tern",
      ],
      roles.host =
        {
          user
            | doc "Unprivileged user owning state_dir and running tern-remote.service."
            | onix.UnixName
            | default
            = "brittonr",
          group
            | doc "Group owning state_dir and running tern-remote.service."
            | onix.UnixName
            | default
            = "users",
          state_dir
            | doc "Persistent non-store state directory for Tern remote keys and session state."
            | StateDirPath
            | default
            = "/var/lib/tern-remote",
          listen_addr
            | doc "UDP bind address in IP:PORT form (default 0.0.0.0:8376; port must be in 1..=65535)."
            | ListenAddr
            | default
            = "0.0.0.0:8376",
          lan_interface
            | doc "Optional physical LAN interface scoping the UDP firewall rule (tailscale0 is forbidden; omit to allow both LAN and Tailscale/mobile clients)."
            | LanInterface
            | optional,
          relay
            | doc "Optional Tern relay setting (omit to use Tern's default relay for mobile/iPhone roaming, or set \"none\" for direct-LAN-only)."
            | RelaySpec
            | optional,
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
      if !_validated then
        std.fail_with "unreachable"
      else
        let resolved_port = extract_socket_port cfg.listen_addr in
        let relay_flag =
          if std.record.has_field "relay" cfg then
            " --relay %{cfg.relay}"
          else
            ""
        in
        let state_dir_service_opts =
        if cfg.state_dir == "/var/lib/tern-remote" then
          {
            StateDirectory = "tern-remote",
            StateDirectoryMode = "0700",
          }
        else
          {}
      in
      let firewall_cfg =
          if std.record.has_field "lan_interface" cfg then
            {
              interfaces."%{cfg.lan_interface}".allowed_udp_ports = [resolved_port],
            }
          else
            {
              allowed_udp_ports = [resolved_port],
            }
        in
        {
          output.host = {
            packages = [p.tern],
            tmpfiles = [
              "d %{cfg.state_dir} 0700 %{cfg.user} %{cfg.group} -",
            ],
            units."tern-remote.service" = {
              sections = {
                Unit = {
                  Description = "Tern 1.0.0 remote session & post-quantum (Ed448+ML-DSA-44) multiplexing daemon",
                  After = ["network-online.target"],
                  Wants = ["network-online.target"],
                  StartLimitBurst = "5",
                  StartLimitIntervalSec = "60s",
                },
                Service =
                  {
                    Type = "simple",
                    User = cfg.user,
                    Group = cfg.group,
                    WorkingDirectory = "/home/%{cfg.user}",
                    Environment = [
                      "HOME=/home/%{cfg.user}",
                      "PATH=/run/current-system/sw/bin:/usr/bin:/bin",
                    ],
                    ExecStart = "%{p.tern}/bin/tern remote serve --user --listen %{cfg.listen_addr} --state-dir %{cfg.state_dir}%{relay_flag}",
                    Restart = "on-failure",
                    RestartSec = "5s",
                    TimeoutStartSec = "25s",
                    TimeoutStopSec = "30s",
                    NoNewPrivileges = "yes",
                  }
                  & state_dir_service_opts,
              },
              wanted_by = ["multi-user.target"],
            },
            firewall = firewall_cfg,
          },
        },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_tern = "/nix/store/82myicdq3ir668garlgx1x31lif0zm4j-tern-1.0.0-x86_64-v2" in
      let mock_pkgs = {
        tern = mock_tern,
      }
      in
      let run = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "tern-remote",
              role_name = 'host,
              instance_name = "tern-remote",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run "aspen2" {} in
      let scoped_direct =
        run "aspen2" {
          listen_addr | force = "192.168.1.130:8377",
          lan_interface = "enp191s0",
          relay = "none",
        }
      in
      let unit = sample.units."tern-remote.service" in
      let svc = unit.sections.Service in
      let scoped_svc = scoped_direct.units."tern-remote.service".sections.Service in
      let has_nix_pkg = fun pkg =>
        pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg
      in
      let plain_cfg = {
        user = "brittonr",
        group = "users",
        state_dir = "/var/lib/tern-remote",
        listen_addr = "0.0.0.0:8376",
      }
      in
      [
        # Strictly ZERO-NIX package surface (ONLY tern)
        interface.packages == ["tern"],
        !(std.array.any has_nix_pkg interface.packages),
        std.is_string (std.serialize 'Json interface.roles.host),
        sample.packages == [mock_tern],

        # tmpfiles & default systemd unit
        sample.tmpfiles == ["d /var/lib/tern-remote 0700 brittonr users -"],
        unit.sections.Unit.Description == "Tern 1.0.0 remote session & post-quantum (Ed448+ML-DSA-44) multiplexing daemon",
        unit.sections.Unit.After == ["network-online.target"],
        unit.sections.Unit.Wants == ["network-online.target"],
        svc.Type == "simple",
        svc.User == "brittonr",
        svc.Group == "users",
        svc.WorkingDirectory == "/home/brittonr",
        svc.Environment == ["HOME=/home/brittonr", "PATH=/run/current-system/sw/bin:/usr/bin:/bin"],
        svc.ExecStart == "%{mock_tern}/bin/tern remote serve --user --listen 0.0.0.0:8376 --state-dir /var/lib/tern-remote",
        !(std.string.contains "--relay" svc.ExecStart),
        svc.Restart == "on-failure",
        svc.RestartSec == "5s",
        svc.NoNewPrivileges == "yes",
        svc.StateDirectory == "tern-remote",
        svc.StateDirectoryMode == "0700",
        unit.wanted_by == ["multi-user.target"],

        # Optional relay & LAN-scoped firewall
        scoped_svc.ExecStart == "%{mock_tern}/bin/tern remote serve --user --listen 192.168.1.130:8377 --state-dir /var/lib/tern-remote --relay none",
        sample.firewall.allowed_udp_ports == [8376],
        scoped_direct.firewall.interfaces.enp191s0.allowed_udp_ports == [8377],

        # Zero Clan vars / dangling credentials
        credentials.assert_zero_clan_vars { host = sample },
        credentials.assert_no_dangling_credentials { host = sample },

        # Positive & negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { listen_addr | force = "[::]:8376", relay = "none", lan_interface = "enp191s0" })),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "0.0.0.0:0" }))
          "1..=65535",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "0.0.0.0:70000" }))
          "1..=65535",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "999.1.1.1:8376" }))
          "IP:PORT",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "[abcdef]:8376" }))
          "IP:PORT",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "[:]:8376" }))
          "IP:PORT",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "/var/lib/../etc" }))
          "traversal-free",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "/nix/store/tern" }))
          "non-store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "/run/secrets/tern" }))
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lan_interface = "tailscale0" }))
          "tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { relay = "bad relay" }))
          "whitespace",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { private_key = "forbidden" }))
          "inline secret fields",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
