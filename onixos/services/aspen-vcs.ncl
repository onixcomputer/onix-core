# Native OnixOS Aspen VCS Gateway daemon (`aspen-vcs-gateway.service`).
#
# Provides local BLAKE3 CAS + Redb index storage and Copy-on-Write (CoW)
# workspace synchronization (`/var/lib/aspen-vcs`) over direct-LAN Aspen/Iroh
# QUIC across all 5 fleet hosts.
#
# Parity target: `modules/aspen-fabric/vcs-gateway.nix`.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let is_valid_state_dir = fun v =>
    std.is_string v
    && std.string.length v > 1
    && std.string.is_match "^/[^\\s\\n\\r]+$" v
    && !(std.string.is_match "/$" v)
    && !(credentials.has_path_traversal v)
    && !(credentials.is_forbidden_secret_path v)
    && !(std.string.is_match "^/nix/store(/|$)" v)
  in
  let is_valid_vcs_bin = fun v =>
    std.is_string v
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(credentials.has_path_traversal v)
    && std.string.is_match "^/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+/bin/aspen-vcs$" v
  in
  let store_root_of_bin = fun bin_path =>
    let suffix = "/bin/aspen-vcs" in
    std.string.substring 0 (std.string.length bin_path - std.string.length suffix) bin_path
  in
  let is_fabric_port_id = fun v =>
    std.is_string v && std.string.is_match "^[a-z0-9][a-z0-9._-]{1,126}\\.v[0-9]+$" v
  in
  let is_valid_lan_interface = fun v =>
    std.is_string v
    && std.string.length v > 0
    && v != "tailscale0"
    && !(std.string.is_match "[\\s\\n\\r]" v)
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
  let StandaloneVcsBin =
    std.contract.custom (fun label value =>
      if is_valid_vcs_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid aspen_vcs_bin '%{std.to_string value}': expected /nix/store/<32-char-hash>-<name>/bin/aspen-vcs"
        |> std.contract.blame
    )
  in
  let FabricPortId = std.contract.from_predicate is_fabric_port_id in
  let LanInterface = std.contract.from_predicate is_valid_lan_interface in
  let CowMode = [| 'auto, 'reflink, 'overlayfs, 'copy |] in
  let cow_mode_str = fun mode =>
    mode
    |> match {
      'auto => "auto",
      'reflink => "reflink",
      'overlayfs => "overlayfs",
      'copy => "copy",
    }
  in
  let PeerNode = {
    host | onix.NonEmptyString,
    lan_ipv4 | fleet.DirectLanIpv4,
    endpoint_id | fleet.LowerHex64,
    iroh_port | onix.Port | default = 9435,
  }
  in
  let forbidden_inline_secret_fields = [
    "private_key",
    "iroh_secret_key",
    "secret",
    "password",
    "token",
    "bearer_token",
    "kek",
  ]
  in
  let _validate_settings_impl = fun cfg machine_name =>
    let present_forbidden =
      forbidden_inline_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let has_bin = std.record.has_field "aspen_vcs_bin" cfg in
    let has_lan_interface = std.record.has_field "lan_interface" cfg in
    let has_self_lan = std.record.has_field "lan_ipv4" cfg in
    let has_self_endpoint = std.record.has_field "self_endpoint_id" cfg in
    let peer_hosts = cfg.peers |> std.array.map (fun peer => peer.host) in
    let peer_ips = cfg.peers |> std.array.map (fun peer => peer.lan_ipv4) in
    let peer_ids = cfg.peers |> std.array.map (fun peer => peer.endpoint_id) in
    if std.array.length present_forbidden > 0 then
      'Error {
        message = "aspen-vcs rejects inline secret fields: %{std.string.join ", " present_forbidden}",
      }
    else if has_bin && !(is_valid_vcs_bin cfg.aspen_vcs_bin) then
      'Error {
        message = "aspen-vcs invalid aspen_vcs_bin '%{std.to_string cfg.aspen_vcs_bin}': expected /nix/store/<32-char-hash>-<name>/bin/aspen-vcs",
      }
    else if !(is_valid_state_dir cfg.state_dir) then
      'Error {
        message = "aspen-vcs state_dir must be a non-root, non-store, traversal-free absolute path without /run/secrets",
      }
    else if !(fleet.is_loopback_addr_port cfg.listen_addr) then
      'Error {
        message = "aspen-vcs listen_addr must bind loopback only (127.0.0.1:<port> or [::1]:<port>)",
      }
    else if has_lan_interface && !(is_valid_lan_interface cfg.lan_interface) then
      'Error {
        message = "aspen-vcs lan_interface must be a physical LAN interface and never tailscale0",
      }
    else if has_self_lan && !(fleet.is_direct_lan_ipv4 cfg.lan_ipv4) then
      'Error {
        message = "aspen-vcs lan_ipv4 must be an RFC1918 direct-LAN IPv4 address",
      }
    else if has_self_lan && !has_lan_interface then
      'Error {
        message = "aspen-vcs lan_ipv4 requires lan_interface to scope the direct-LAN UDP firewall rule (global firewall openings are forbidden)",
      }
    else if has_self_endpoint && !(fleet.is_lower_hex64 cfg.self_endpoint_id) then
      'Error {
        message = "aspen-vcs self_endpoint_id must be a 64-character lowercase hex Ed25519 key",
      }
    else if std.array.any (fun peer => peer.host == machine_name) cfg.peers then
      'Error {
        message = "aspen-vcs peers must not include self host '%{machine_name}'",
      }
    else if fleet.has_duplicates peer_hosts then
      'Error {
        message = "aspen-vcs peers host names must be unique",
      }
    else if fleet.has_duplicates peer_ips then
      'Error {
        message = "aspen-vcs peers lan_ipv4 addresses must be unique",
      }
    else if fleet.has_duplicates peer_ids then
      'Error {
        message = "aspen-vcs peers endpoint_id values must be unique",
      }
    else if cfg.tasks_max <= 0 then
      'Error {
        message = "aspen-vcs tasks_max must be positive",
      }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/aspen-vcs",
        description = "Native OnixOS Aspen VCS CAS/Redb + CoW workspace sync gateway (`aspen-vcs-gateway.service`) over direct-LAN Aspen/Iroh QUIC.",
        categories = ["vcs", "storage", "fleet", "aspen"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/aspen-fabric/vcs-gateway.nix; this module emits the native OnixOS systemd-host aspen-vcs-gateway.service unit, /var/lib/aspen-vcs tmpfiles, and /etc/aspen-fabric/vcs-gateway.json.",
          },
        ],
      },
      packages = ["molten"],
      roles.host = {
        aspen_vcs_bin
          | doc "Optional pinned Nix store path to the standalone `aspen-vcs` binary (`/nix/store/<hash>-<name>/bin/aspen-vcs`)."
          | StandaloneVcsBin
          | optional,
        user
          | doc "Dedicated unprivileged system user running aspen-vcs-gateway.service."
          | onix.UnixName
          | default
          = "aspen-vcs",
        group
          | doc "Primary group owning /var/lib/aspen-vcs CAS/Redb state."
          | onix.UnixName
          | default
          = "aspen-vcs",
        state_dir
          | doc "Durable local state root for Aspen VCS CAS blobs, Redb index, and CoW workspaces."
          | StateDirPath
          | default
          = "/var/lib/aspen-vcs",
        cow_mode
          | doc "Copy-on-Write workspace materialization strategy ('auto, 'reflink, 'overlayfs, or 'copy)."
          | CowMode
          | default
          = 'auto,
        listen_addr
          | doc "Loopback-only HTTP/RPC gateway listen address for local VCS clients."
          | fleet.LoopbackAddrPort
          | default
          = "127.0.0.1:9434",
        iroh_port
          | doc "Direct RFC1918 LAN UDP port for Aspen VCS Iroh QUIC CAS/workspace sync."
          | onix.Port
          | default
          = 9435,
        dataspace_port
          | doc "Aspen Dataspace protocol port ID used for peer VCS object and CoW workspace sync."
          | FabricPortId
          | default
          = "onix.mesh.vcs.sync.v1",
        lan_ipv4
          | doc "Optional direct RFC1918 LAN IPv4 address for Iroh QUIC binding."
          | fleet.DirectLanIpv4
          | optional,
        lan_interface
          | doc "Optional physical LAN interface scoping the UDP firewall rule (tailscale0 is forbidden)."
          | LanInterface
          | optional,
        self_endpoint_id
          | doc "Optional 64-lowercase-hex Ed25519 Iroh EndpointId of this host."
          | fleet.LowerHex64
          | optional,
        peers
          | doc "Direct-LAN Iroh peers participating in Aspen VCS CAS/workspace sync."
          | Array PeerNode
          | default
          = [],
        memory_max
          | doc "Bounded systemd cgroup MemoryMax limit for aspen-vcs-gateway.service."
          | onix.NonEmptyString
          | default
          = "1G",
        tasks_max
          | doc "Bounded systemd cgroup TasksMax limit for aspen-vcs-gateway.service."
          | onix.PositiveInteger
          | default
          = 256,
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
      if !_validated then
        std.fail_with "unreachable"
      else
        let has_bin = std.record.has_field "aspen_vcs_bin" cfg in
        let exec_bin =
          if has_bin then
            cfg.aspen_vcs_bin
          else
            "%{p.molten}/bin/aspen-vcs"
        in
        let host_packages =
          if has_bin then
            [store_root_of_bin cfg.aspen_vcs_bin]
          else
            [p.molten]
        in
        let resolved_cas_dir = "%{cfg.state_dir}/cas" in
        let resolved_redb_path = "%{cfg.state_dir}/index.redb" in
        let resolved_workspaces_dir = "%{cfg.state_dir}/workspaces" in
        let listen_ip =
          if std.record.has_field "lan_ipv4" cfg then cfg.lan_ipv4 else "127.0.0.1"
        in
        let self_eid =
          if std.record.has_field "self_endpoint_id" cfg then cfg.self_endpoint_id else null
        in
        let peer_docs =
          cfg.peers
          |> std.array.map (fun peer =>
            let port = if std.record.has_field "iroh_port" peer then peer.iroh_port else cfg.iroh_port in
            {
              host = peer.host,
              lan_address = peer.lan_ipv4,
              iroh_port = port,
              iroh_endpoint_id = peer.endpoint_id,
              iroh_url = "iroh://%{peer.endpoint_id}@%{peer.lan_ipv4}:%{std.to_string port}",
            }
          )
        in
        let config_json =
          std.serialize 'Json {
            schema = "aspen.vcs-gateway.config.v1",
            node_id = "node:%{args.machine_name}",
            host = args.machine_name,
            listen_address = cfg.listen_addr,
            storage = {
              state_dir = cfg.state_dir,
              cas_dir = resolved_cas_dir,
              redb_index_path = resolved_redb_path,
              workspaces_dir = resolved_workspaces_dir,
              cow_mode = cow_mode_str cfg.cow_mode,
              hash_algorithm = "blake3",
            },
            iroh = {
              transport = "iroh-direct-lan",
              dataspace_port = cfg.dataspace_port,
              listen_address = "%{listen_ip}:%{std.to_string cfg.iroh_port}",
              iroh_endpoint_id = self_eid,
              iroh_fleet_registry = "/etc/kiln/iroh-fleet.json",
              allow_public_relays = false,
              peers = peer_docs,
            },
          }
          ++ "\n"
        in
        let state_dir_opts =
          if cfg.state_dir == "/var/lib/aspen-vcs" then
            {
              StateDirectory = "aspen-vcs",
              StateDirectoryMode = "0750",
            }
          else
            {}
        in
        let firewall_cfg =
          if std.record.has_field "lan_interface" cfg then
            {
              allowed_tcp_ports = [],
              allowed_udp_ports = [],
              interfaces."%{cfg.lan_interface}" = {
                allowed_tcp_ports = [],
                allowed_udp_ports = [cfg.iroh_port],
              },
            }
          else
            {
              allowed_tcp_ports = [],
              allowed_udp_ports = [],
            }
        in
        {
          output.host = {
            packages = host_packages,
            users."%{cfg.user}" = {
              group = cfg.group,
              home = cfg.state_dir,
              description = "Aspen VCS CAS/Redb + CoW workspace sync gateway",
            },
            groups."%{cfg.group}" = {},
            tmpfiles = [
              "d %{cfg.state_dir} 0750 %{cfg.user} %{cfg.group} -",
              "d %{resolved_cas_dir} 0750 %{cfg.user} %{cfg.group} -",
              "d %{resolved_workspaces_dir} 0750 %{cfg.user} %{cfg.group} -",
              "d /run/aspen-vcs 0750 %{cfg.user} %{cfg.group} -",
            ],
            environment = {
              ASPEN_VCS_GATEWAY_CONFIG = "/etc/aspen-fabric/vcs-gateway.json",
              ASPEN_VCS_STATE_DIR = cfg.state_dir,
            },
            files = {
              "aspen-fabric/vcs-gateway.json" = {
                text = config_json,
                mode = "0644",
              },
            },
            firewall = firewall_cfg,
            units."aspen-vcs-gateway.service" = {
              sections = {
                Unit = {
                  Description = "Aspen VCS CAS/Redb + CoW workspace sync gateway over Aspen/Iroh",
                  After = ["local-fs.target", "network-online.target"],
                  Wants = ["network-online.target"],
                  ConditionFileIsExecutable = exec_bin,
                },
                Service =
                  {
                    Type = "simple",
                    User = cfg.user,
                    Group = cfg.group,
                    RuntimeDirectory = "aspen-vcs",
                    RuntimeDirectoryMode = "0750",
                    WorkingDirectory = cfg.state_dir,
                    ExecStart = std.string.join " " [
                      exec_bin,
                      "gateway",
                      "--config",
                      "/etc/aspen-fabric/vcs-gateway.json",
                      "--state-dir",
                      fleet.shell_arg cfg.state_dir,
                      "--listen",
                      fleet.shell_arg cfg.listen_addr,
                    ],
                    Restart = "on-failure",
                    RestartSec = "5s",
                    TimeoutStopSec = "30s",
                    KillSignal = "SIGTERM",
                    UMask = "0027",
                    MemoryMax = cfg.memory_max,
                    TasksMax = std.to_string cfg.tasks_max,
                    NoNewPrivileges = "yes",
                    ProtectSystem = "strict",
                    ProtectHome = "yes",
                    PrivateTmp = "yes",
                    PrivateDevices = "yes",
                    ProtectKernelTunables = "yes",
                    ProtectKernelModules = "yes",
                    ProtectControlGroups = "yes",
                    MemoryDenyWriteExecute = "yes",
                    InaccessiblePaths = ["/run/secrets"],
                    ReadWritePaths = [cfg.state_dir, "/run/aspen-vcs"],
                    ReadOnlyPaths = ["/etc/aspen-fabric/vcs-gateway.json"],
                    RestrictSUIDSGID = "yes",
                    LockPersonality = "yes",
                    RestrictRealtime = "yes",
                    RestrictNamespaces = "yes",
                    RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6", "AF_NETLINK"],
                    SystemCallArchitectures = "native",
                    SystemCallFilter = ["@system-service", "~@privileged", "~@resources"],
                  }
                  & state_dir_opts,
              },
              wanted_by = ["multi-user.target"],
            },
          },
        },

    tests | not_exported =
      let base_cfg = {
        user = "aspen-vcs",
        group = "aspen-vcs",
        state_dir = "/var/lib/aspen-vcs",
        cow_mode = 'auto,
        listen_addr = "127.0.0.1:9434",
        iroh_port = 9435,
        dataspace_port = "onix.mesh.vcs.sync.v1",
        lan_ipv4 = "192.168.1.252",
        lan_interface = "enp13s0",
        self_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
        peers = [
          {
            host = "aspen1",
            lan_ipv4 = "192.168.1.239",
            endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
            iroh_port = 9435,
          },
        ],
        memory_max = "1G",
        tasks_max = 256,
      }
      in
      let sample =
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-vcs",
              role_name = 'host,
              instance_name = "aspen-vcs",
              machine_name = "britton-desktop",
              settings = base_cfg,
              packages = {
                molten = "/nix/store/molten-pkg",
              },
            }
          )
        ).output.host
      in
      let cfg_doc = std.deserialize 'Json sample.files."aspen-fabric/vcs-gateway.json".text in
      let svc = sample.units."aspen-vcs-gateway.service".sections.Service in
      let standalone_bin = "/nix/store/0123456789abcdefghijklmnopqrstuv-aspen-vcs-0.1.0/bin/aspen-vcs" in
      let standalone_sample =
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-vcs",
              role_name = 'host,
              instance_name = "aspen-vcs",
              machine_name = "britton-desktop",
              settings = base_cfg & { aspen_vcs_bin = standalone_bin },
              packages = {
                molten = "/nix/store/molten-pkg",
              },
            }
          )
        ).output.host
      in
      let loopback_only_cfg =
        base_cfg
        |> std.record.remove "lan_ipv4"
        |> std.record.remove "lan_interface"
      in
      let loopback_only_sample =
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-vcs",
              role_name = 'host,
              instance_name = "aspen-vcs",
              machine_name = "britton-desktop",
              settings = loopback_only_cfg,
              packages = {
                molten = "/nix/store/molten-pkg",
              },
            }
          )
        ).output.host
      in
      [
        cfg_doc.schema == "aspen.vcs-gateway.config.v1",
        cfg_doc.host == "britton-desktop",
        cfg_doc.listen_address == "127.0.0.1:9434",
        cfg_doc.storage.state_dir == "/var/lib/aspen-vcs",
        cfg_doc.storage.cas_dir == "/var/lib/aspen-vcs/cas",
        cfg_doc.storage.redb_index_path == "/var/lib/aspen-vcs/index.redb",
        cfg_doc.storage.workspaces_dir == "/var/lib/aspen-vcs/workspaces",
        cfg_doc.storage.cow_mode == "auto",
        cfg_doc.iroh.allow_public_relays == false,
        std.array.length cfg_doc.iroh.peers == 1,
        svc.StateDirectory == "aspen-vcs",
        svc.MemoryDenyWriteExecute == "yes",
        std.string.contains "--listen 127.0.0.1:9434" svc.ExecStart,
        sample.units."aspen-vcs-gateway.service".wanted_by == ["multi-user.target"],
        sample.firewall.allowed_tcp_ports == [],
        sample.firewall.allowed_udp_ports == [],
        sample.firewall.interfaces.enp13s0.allowed_udp_ports == [9435],
        loopback_only_sample.firewall.allowed_tcp_ports == [],
        loopback_only_sample.firewall.allowed_udp_ports == [],
        standalone_sample.packages == ["/nix/store/0123456789abcdefghijklmnopqrstuv-aspen-vcs-0.1.0"],
        std.string.contains standalone_bin standalone_sample.units."aspen-vcs-gateway.service".sections.Service.ExecStart,
        onix.testing.assert_error_contains
          (_validate_settings_impl (std.record.remove "lan_interface" base_cfg) "britton-desktop")
          "requires lan_interface",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { secret = "bad" }) "britton-desktop")
          "rejects inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { listen_addr | force = "0.0.0.0:9434" }) "britton-desktop")
          "loopback only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { lan_interface | force = "tailscale0" }) "britton-desktop")
          "never tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { state_dir | force = "/run/secrets/vcs" }) "britton-desktop")
          "non-store",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                base_cfg
                & {
                  peers | force = [
                    {
                      host = "britton-desktop",
                      lan_ipv4 = "192.168.1.252",
                      endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
                    },
                  ],
                }
              )
              "britton-desktop"
          )
          "must not include self host",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
