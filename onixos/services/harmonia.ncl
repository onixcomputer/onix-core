# Native OnixOS Harmonia Nix binary cache server (`harmonia.service`).
#
# Emits:
# - Static `harmonia:harmonia` system user and group
# - `/etc/harmonia/settings.toml` (`bind`, `workers`, `max_connection_rate`,
#   `priority`, optional `virtual_nix_store` and `enable_compression`)
# - `harmonia.service` running `harmonia-cache` with `CONFIG_FILE=/etc/harmonia/settings.toml`,
#   `SIGN_KEY_PATHS=%d/sign-key-0 ...` backed by systemd `LoadCredential` referencing
#   sops-decrypted `/run/artifacts/nix-signing-key/key` paths
#   (zero inline private keys; raw `/run/secrets/...` paths rejected at eval time!)
# - Direct LAN TCP `port` (default 5000) firewall opening on `lan_interface`
#
# Parity target: modules/harmonia/ + inventory/services/services.ncl +
# upstream nixpkgs services/networking/harmonia.nix.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_valid_bind = fun v =>
    std.is_string v
    && (
      std.string.is_match "^\\[::\\]:[0-9]{1,5}$" v
      || std.string.is_match "^\\[::1\\]:[0-9]{1,5}$" v
      || std.string.is_match "^[0-9]{1,3}(\\.[0-9]{1,3}){3}:[0-9]{1,5}$" v
    )
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let BindSpec = std.contract.from_predicate is_valid_bind in
  let forbidden_secret_fields = [
    "private_key",
    "signing_key",
    "secret_key",
    "sign_key_content",
  ]
  in
  let _validate_settings_impl = fun cfg _machine_name =>
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let port_str = std.to_string cfg.port in
    let forbidden_keys =
      cfg.sign_key_paths
      |> std.array.filter credentials.is_forbidden_secret_path
    in
    let bad_keys =
      cfg.sign_key_paths
      |> std.array.filter (fun k => !(credentials.is_valid_secret_path k))
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "harmonia rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_valid_bind cfg.bind) then
      'Error { message = "harmonia bind must be IPv4:port, [::]:port, or [::1]:port, got '%{cfg.bind}'" }
    else if !(std.string.is_match ":%{port_str}$" cfg.bind) then
      'Error { message = "harmonia bind '%{cfg.bind}' must match configured port %{port_str}" }
    else if std.array.length cfg.sign_key_paths == 0 then
      'Error { message = "harmonia sign_key_paths must reference at least one sops-decrypted signing key path" }
    else if std.array.length forbidden_keys > 0 then
      'Error { message = "harmonia sign_key_paths rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.array.length bad_keys > 0 then
      'Error { message = "harmonia sign_key_paths entries must be valid absolute secret paths (e.g. /run/artifacts/nix-signing-key/key)" }
    else if cfg.workers <= 0 then
      'Error { message = "harmonia workers must be positive" }
    else if cfg.max_connection_rate <= 0 then
      'Error { message = "harmonia max_connection_rate must be positive" }
    else if std.record.has_field "lan_interface" cfg && (cfg.lan_interface == "" || cfg.lan_interface == "lo") then
      'Error { message = "harmonia lan_interface must name a non-loopback interface" }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/harmonia",
        description = "Native OnixOS Harmonia Nix binary cache server (harmonia.service) with LoadCredential signing keys, /etc/harmonia/settings.toml, static harmonia:harmonia user, and direct LAN TCP 5000 firewalling.",
        categories = ["nix", "cache", "harmonia"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/harmonia; this module emits native OnixOS systemd-host harmonia.service, /etc/harmonia/settings.toml, static harmonia:harmonia user, and direct LAN TCP firewall rules.",
          },
        ],
      },
      packages = [
        "harmonia",
      ],
      roles.host = {
        user
          | doc "Static system user running harmonia.service."
          | onix.UnixName
          | default
          = "harmonia",
        group
          | doc "Static primary group for harmonia.service."
          | onix.UnixName
          | default
          = "harmonia",
        bind
          | doc "Listen address:port for harmonia-cache (default 192.168.1.239:5000; also accepts [::]:5000)."
          | BindSpec
          | default
          = "192.168.1.239:5000",
        port
          | doc "TCP port opened in the firewall when open_firewall is true (must match bind port)."
          | onix.Port
          | default
          = 5000,
        workers
          | doc "Number of HTTP worker threads."
          | onix.PositiveInteger
          | default
          = 4,
        max_connection_rate
          | doc "Maximum accepted connections per second per worker."
          | onix.PositiveInteger
          | default
          = 256,
        priority
          | doc "Binary cache priority advertised in /nix-cache-info (lower = preferred)."
          | std.number.Nat
          | default
          = 30,
        sign_key_paths
          | doc "Runtime paths to sops-decrypted Nix signing private keys loaded via systemd LoadCredential (never inline keys or raw /run/secrets paths)."
          | Array credentials.SecretPath
          | default
          = ["/run/artifacts/nix-signing-key/key"],
        lan_interface
          | doc "Optional physical LAN interface name (e.g. enp191s0) scoping TCP port 5000 firewall rules."
          | onix.NonEmptyString
          | optional,
        open_firewall
          | doc "Open TCP port (default 5000) in the host firewall."
          | Bool
          | default
          = true,
        virtual_nix_store
          | doc "Optional virtual_nix_store override written to settings.toml."
          | AbsolutePath
          | optional,
        enable_compression
          | doc "Optional enable_compression setting written to settings.toml."
          | Bool
          | optional,
        credentials_mode
          | doc "Credential delivery mode: 'artifact (Clan /run/artifacts/...) or 'socket (live onix-creds-agent AF_UNIX socket with zero Clan vars)."
          | credentials.CredentialsMode
          | default
          = 'artifact,
        credentials_socket
          | doc "AF_UNIX socket path for systemd LoadCredential= when credentials_mode == 'socket."
          | credentials.NonStoreSecretPath
          | default
          = "/run/onix-creds/socket",
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _validated =
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let config_etc_path = "/etc/harmonia/settings.toml" in
      let settings_record =
        {
          bind = cfg.bind,
          workers = cfg.workers,
          max_connection_rate = cfg.max_connection_rate,
          priority = cfg.priority,
        }
        & (if std.record.has_field "virtual_nix_store" cfg then { virtual_nix_store = cfg.virtual_nix_store } else {})
        & (if std.record.has_field "enable_compression" cfg then { enable_compression = cfg.enable_compression } else {})
      in
      let settings_toml = std.serialize 'Toml settings_record in
      let indexed_keys =
        cfg.sign_key_paths
        |> std.array.map_with_index (fun idx key_path => {
          id = "sign-key-%{std.to_string idx}",
          path = key_path,
        })
      in
      let load_credentials =
        indexed_keys
        |> std.array.map (fun k =>
          (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket k.id k.path).directive
        )
      in
      let unit_ordering =
        credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"]
      in
      let sign_key_env_value =
        indexed_keys
        |> std.array.map (fun k => "%d/%{k.id}")
        |> std.string.join " "
      in
      let firewall_out =
        if !cfg.open_firewall then
          {}
        else if std.record.has_field "lan_interface" cfg then
          {
            interfaces."%{cfg.lan_interface}" = {
              allowed_tcp_ports = [cfg.port],
              allowed_udp_ports = [],
            },
          }
        else
          {
            allowed_tcp_ports = [cfg.port],
            allowed_udp_ports = [],
          }
      in
      let artifact_specs =
        cfg.sign_key_paths |> std.array.map (fun key_path => { path = key_path, secret = true })
      in
      {
        output =
          {
            host = {
              packages = [p.harmonia],
              users."%{cfg.user}" = {
                group = cfg.group,
                description = "Harmonia Nix binary cache daemon",
              },
              groups."%{cfg.group}" = {},
              files = {
                "harmonia/settings.toml".text = settings_toml,
              },
              units."harmonia.service" = {
                sections = {
                  Unit =
                    {
                      Description = "Harmonia Nix binary cache server (%{cfg.bind})",
                    }
                    & unit_ordering,
                  Service = {
                    Type = "notify",
                    WatchdogSec = "15",
                    User = cfg.user,
                    Group = cfg.group,
                    RuntimeDirectory = "harmonia",
                    RuntimeDirectoryMode = "0750",
                    LoadCredential = load_credentials,
                    Environment = [
                      "CONFIG_FILE=%{config_etc_path}",
                      "SIGN_KEY_PATHS=%{sign_key_env_value}",
                      "HOME=/run/harmonia",
                    ],
                    ExecStart = "%{p.harmonia}/bin/harmonia-cache",
                    Restart = "on-failure",
                    RestartSec = "5",
                    UMask = "0066",
                    LimitNOFILE = "65536",
                    CapabilityBoundingSet = "",
                    NoNewPrivileges = "true",
                    PrivateDevices = "true",
                    PrivateTmp = "true",
                    ProtectClock = "true",
                    ProtectControlGroups = "true",
                    ProtectHome = "true",
                    ProtectHostname = "true",
                    ProtectKernelLogs = "true",
                    ProtectKernelModules = "true",
                    ProtectKernelTunables = "true",
                    ProtectSystem = "strict",
                    LockPersonality = "true",
                    MemoryDenyWriteExecute = "true",
                    RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                    RestrictNamespaces = "true",
                    RestrictRealtime = "true",
                    RestrictSUIDSGID = "true",
                    SystemCallArchitectures = "native",
                  },
                },
                wanted_by = ["multi-user.target"],
              },
              firewall = firewall_out,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        harmonia = "/nix/store/00000000000000000000000000000000-harmonia",
      }
      in
      let run_output = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "harmonia",
              role_name = 'host,
              instance_name = "harmonia",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let aspen1_out = run_output { lan_interface = "enp191s0" } in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let ipv6_any_out = run_output {
        bind | force = "[::]:5000",
        sign_key_paths | force = ["/run/artifacts/nix-signing-key-alt/key"],
      }
      in
      let ipv6_any = ipv6_any_out.host | onix.host.HostOutput in
      let unit = aspen1.units."harmonia.service" in
      let toml = aspen1.files."harmonia/settings.toml".text in
      let plain_cfg = {
        user = "harmonia",
        group = "harmonia",
        bind = "192.168.1.239:5000",
        port = 5000,
        workers = 4,
        max_connection_rate = 256,
        priority = 30,
        sign_key_paths = ["/run/artifacts/nix-signing-key/key"],
        open_firewall = true,
      }
      in
      [
        # Positive: aspen1 direct LAN Harmonia unit + settings.toml + LoadCredential
        aspen1.users.harmonia.group == "harmonia",
        unit.wanted_by == ["multi-user.target"],
        unit.sections.Service.User == "harmonia",
        unit.sections.Service.Group == "harmonia",
        unit.sections.Service.ExecStart == "/nix/store/00000000000000000000000000000000-harmonia/bin/harmonia-cache",
        unit.sections.Service.LoadCredential == ["sign-key-0:/run/artifacts/nix-signing-key/key"],
        aspen1_out.artifacts."nix-signing-key".files.key.secret,
        credentials.assert_no_dangling_credentials aspen1_out,
        std.array.elem "CONFIG_FILE=/etc/harmonia/settings.toml" unit.sections.Service.Environment,
        std.array.elem "SIGN_KEY_PATHS=%d/sign-key-0" unit.sections.Service.Environment,
        std.array.elem "HOME=/run/harmonia" unit.sections.Service.Environment,
        std.string.contains "bind = \"192.168.1.239:5000\"" toml,
        std.string.contains "workers = 4" toml,
        std.string.contains "max_connection_rate = 256" toml,
        std.string.contains "priority = 30" toml,
        aspen1.firewall.interfaces.enp191s0.allowed_tcp_ports == [5000],

        # Positive: [::]:5000 + alternate /run/artifacts/... signing key path
        std.string.contains "bind = \"[::]:5000\"" ipv6_any.files."harmonia/settings.toml".text,
        ipv6_any.units."harmonia.service".sections.Service.LoadCredential
        == ["sign-key-0:/run/artifacts/nix-signing-key-alt/key"],
        ipv6_any_out.artifacts."nix-signing-key-alt".files.key.secret,
        credentials.assert_no_dangling_credentials ipv6_any_out,
        ipv6_any.firewall.allowed_tcp_ports == [5000],

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { private_key = "inline-secret" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bind | force = "192.168.1.239:5001" }) "aspen1")
          "must match configured port 5000",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { sign_key_paths | force = [] }) "aspen1")
          "at least one sops-decrypted signing key path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { sign_key_paths | force = ["/run/secrets/vars/nix-signing-key/key"] }) "aspen1")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { sign_key_paths | force = ["relative/key"] }) "aspen1")
          "absolute secret paths",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lan_interface = "lo" }) "aspen1")
          "non-loopback interface",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
