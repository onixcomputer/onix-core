# Native OnixOS 3-node Molten Raft standby voter unit (`kiln-fleet.service`)
# over zero-Tailscale direct LAN Iroh QUIC.
#
# Runs `kiln-fleet run --unified` in `transport_policy = "iroh_only"` mode with:
# - Loopback-only HTTP API (`127.0.0.1:<api_port>`, :8096 on aspen1 to avoid
#   music-assistant:8095, :8095 on britton-desktop and aspen3)
# - Direct LAN Iroh QUIC RPC (`:9421`) and Raft peer transport (`:9420`)
# - Ed25519-pinned `iroh://` `--cluster-peer-api` forwarding between voters
# - glibc arena/trim tuning (`MALLOC_ARENA_MAX=1`, `MALLOC_MMAP_THRESHOLD_=65536`,
#   `MALLOC_TRIM_THRESHOLD_=131072`) for low control-plane RSS
# - Pure Nushell `ExecStartPre` preparation script (zero POSIX shell / Python)
#
# Parity target: modules/kiln-fleet/cluster.nix (upgraded to zero-Tailscale
# direct LAN Iroh).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let raft_topology = import "../lib/raft-topology.ncl" in
  let nu_quote = fleet.nu_quote in
  let shell_arg = fleet.shell_arg in
  let is_direct_lan_ipv4 = fleet.is_direct_lan_ipv4 in
  let is_lower_hex64 = fleet.is_lower_hex64 in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_key_file_path = fun v =>
    std.is_string v && (is_absolute_path v || std.string.is_match "^%d/[A-Za-z0-9._-]+$" v)
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let KeyFilePath = std.contract.from_predicate is_key_file_path in
  let LoopbackOnly = fleet.LoopbackOnly in
  let IrohOnlyPolicy = fleet.IrohOnlyPolicy in
  let has_duplicates = fleet.has_duplicates in
  let _validate_settings_impl = fun cfg machine_name =>
    let node_id =
      if std.record.has_field "node_id" cfg then cfg.node_id else machine_name
    in
    let voter_names = std.record.fields cfg.cluster_nodes in
    let voter_count = std.array.length voter_names in
    let voter_vals = std.record.values cfg.cluster_nodes in
    let voter_ips = voter_vals |> std.array.map (fun n => n.lan_ipv4) in
    let voter_ids = voter_vals |> std.array.map (fun n => n.endpoint_id) in
    let bad_ip = voter_vals |> std.array.filter (fun n => !(is_direct_lan_ipv4 n.lan_ipv4)) in
    let bad_id = voter_vals |> std.array.filter (fun n => !(is_lower_hex64 n.endpoint_id)) in
    let colliding_ports =
      voter_vals
      |> std.array.filter (fun n =>
        let rp = if std.record.has_field "raft_port" n then n.raft_port else 9420 in
        let ip = if std.record.has_field "iroh_rpc_port" n then n.iroh_rpc_port else 9421 in
        rp == ip
      )
    in
    if !(raft_topology.is_valid_raft_voter_count voter_count) then
      'Error { message = "kiln-fleet-cluster requires an odd number >= 3 (3 or 5) of Molten Raft voters, got %{std.to_string voter_count}" }
    else if !(std.record.has_field node_id cfg.cluster_nodes) then
      'Error { message = "kiln-fleet-cluster node_id '%{node_id}' is not declared in cluster_nodes" }
    else if cfg.transport_policy != "iroh_only" then
      'Error { message = "kiln-fleet-cluster requires transport_policy = \"iroh_only\"" }
    else if cfg.http_bind_address != "127.0.0.1" then
      'Error { message = "kiln-fleet-cluster requires loopback-only HTTP bind address 127.0.0.1" }
    else if std.array.length bad_ip > 0 then
      'Error { message = "kiln-fleet-cluster requires RFC1918 direct LAN IPv4 addresses for all voters" }
    else if std.array.length bad_id > 0 then
      'Error { message = "kiln-fleet-cluster requires 64-hex Ed25519 EndpointIds for all voters" }
    else if std.array.length colliding_ports > 0 then
      'Error { message = "kiln-fleet-cluster voter raft_port and iroh_rpc_port must be distinct" }
    else if has_duplicates voter_ips then
      'Error { message = "kiln-fleet-cluster voter lan_ipv4 addresses must be distinct" }
    else if has_duplicates voter_ids then
      'Error { message = "kiln-fleet-cluster voter endpoint_id values must be distinct" }
    else if cfg.tick_ms < 10 || cfg.tick_ms > 2000 then
      'Error { message = "kiln-fleet-cluster tick_ms must be between 10 and 2000" }
    else if !(std.record.has_field cfg.preferred_leader cfg.cluster_nodes) then
      'Error { message = "kiln-fleet-cluster preferred_leader '%{cfg.preferred_leader}' must be a declared voter" }
    else if cfg.bootstrap && node_id != cfg.preferred_leader then
      'Error { message = "kiln-fleet-cluster bootstrap may only be true on preferred_leader '%{cfg.preferred_leader}', not '%{node_id}'" }
    else if std.record.has_field "lan_interface" cfg && cfg.lan_interface == "tailscale0" then
      'Error { message = "kiln-fleet-cluster forbids tailscale0 as lan_interface (zero-Tailscale direct LAN)" }
    else if !(is_key_file_path cfg.key_file) then
      'Error { message = "kiln-fleet-cluster key_file must be an absolute path or systemd credential path (%d/...)" }
    else if credentials.is_forbidden_secret_path cfg.cluster_key_secret_path then
      'Error { message = "kiln-fleet-cluster cluster_key_secret_path rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if !(credentials.is_valid_secret_path cfg.cluster_key_secret_path) then
      'Error { message = "kiln-fleet-cluster cluster_key_secret_path must be a valid absolute secret path" }
    else
      'Ok
  in
  let default_cluster_nodes = fleet.default_cluster_nodes in
  let default_extra_iroh_peers = fleet.default_extra_iroh_peers in
  let default_repositories = [
    "brittonr/aspen",
    "brittonr/kiln-fleet-sandbox",
    "onixcomputer/onix-core",
    "onixcomputer/onix-modules",
    "onixresearch/bounded-exec",
    "onixresearch/cairn",
    "onixresearch/kiln",
    "onixresearch/lattice",
    "onixresearch/mantle",
    "onixresearch/mneme",
    "onixresearch/noble-lang",
    "onixresearch/octet",
    "onixresearch/onix-artifact",
    "onixresearch/valence",
  ]
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/kiln-fleet-cluster",
        description = "Native OnixOS 3-node Molten Raft standby voter (kiln-fleet.service) in iroh_only mode with loopback HTTP, direct LAN Iroh QUIC :9421 + Raft :9420, glibc malloc tuning, and iroh:// peer API forwarding.",
        categories = ["fleet", "consensus", "kiln", "iroh"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/kiln-fleet/cluster.nix; this module emits the native OnixOS systemd-host kiln-fleet.service unit, Nushell prepare script, JSON configs, and direct LAN UDP firewall openings.",
          },
        ],
      },
      packages = [
        "coreutils",
        "herdr-core",
        "iproute2",
        "kiln-fleet",
        "nushell",
      ],
      roles.host = {
        service_user
          | doc "Unprivileged system account owning /var/lib/kiln-fleet and running kiln-fleet.service."
          | onix.UnixName
          | default
          = "kiln-fleet",
        service_group
          | doc "Primary group for the kiln-fleet system user."
          | onix.UnixName
          | default
          = "kiln-fleet",
        authority_operator
          | doc "Operator username recorded as authority_operator in standby fleet config."
          | onix.UnixName
          | default
          = "brittonr",
        herdr_session
          | doc "Headless herdr session name recorded in standby inventory."
          | onix.NonEmptyString
          | default
          = "kiln",
        node_id
          | doc "Static Molten Raft voter node ID (defaults to args.machine_name when omitted)."
          | onix.NonEmptyString
          | optional,
        preferred_leader
          | doc "Preferred Raft leader voter ID passed to --cluster-preferred-leader."
          | onix.NonEmptyString
          | default
          = "britton-desktop",
        bootstrap
          | doc "Pass --cluster-bootstrap (allowed only on preferred_leader)."
          | Bool
          | default
          = false,
        tick_ms
          | doc "Molten Raft tick interval in milliseconds (10..=2000)."
          | onix.PositiveInteger
          | default
          = 150,
        transport_policy
          | doc "Kiln Fleet transport policy (strictly iroh_only)."
          | IrohOnlyPolicy
          | default
          = "iroh_only",
        http_bind_address
          | doc "Loopback-only HTTP API bind address (strictly 127.0.0.1)."
          | LoopbackOnly
          | default
          = "127.0.0.1",
        state_dir
          | doc "Durable Kiln Fleet state directory."
          | AbsolutePath
          | default
          = "/var/lib/kiln-fleet",
        raft_state_dir
          | doc "Durable Redb Raft hard-state, log, and snapshot directory."
          | AbsolutePath
          | default
          = "/var/lib/kiln-fleet/raft-state",
        iroh_secret_key_path
          | doc "Persisted host Ed25519 Iroh secret key path."
          | AbsolutePath
          | default
          = "/var/lib/kiln-fleet/iroh-secret.key",
        cluster_key_secret_path
          | doc "Decrypted shared 32-byte cluster authentication secret passed into LoadCredential=cluster-key (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/kiln-fleet-cluster-key/cluster.key",
        key_file
          | doc "Path passed to --cluster-key-file (defaults to systemd credential %d/cluster-key)."
          | KeyFilePath
          | default
          = "%d/cluster-key",
        lan_interface
          | doc "Optional physical LAN interface name (e.g. enp191s0) to scope UDP firewall rules; never tailscale0."
          | onix.NonEmptyString
          | optional,
        open_firewall
          | doc "Open direct LAN UDP ports for Raft (:9420) and Iroh RPC (:9421); never opens HTTP api_port."
          | Bool
          | default
          = true,
        raft_tcp_fallback
          | doc "Also open TCP on raft_port for legacy transition; defaults to false (pure QUIC UDP)."
          | Bool
          | default
          = false,
        cluster_nodes
          | doc "Odd-parity (3 or 5) static Molten Raft voter map over direct LAN IPv4 (e.g. britton-desktop/aspen1/aspen3 or britton-desktop/aspen2/aspen3); even-node quorum traps fail nickel eval."
          | raft_topology.OddParityVoterTopology onix
          | default
          = default_cluster_nodes,
        extra_iroh_peers
          | doc "Additional non-voter Ed25519 EndpointId -> host label entries accepted by the fleet API."
          | { _ : onix.NonEmptyString }
          | default
          = default_extra_iroh_peers,
        enrolled_repositories
          | doc "Lowercase owner/repo list written to standby enrollment."
          | Array onix.NonEmptyString
          | default
          = default_repositories,
        enrolled_actors
          | doc "Authorized actor identities written to standby enrollment."
          | Array onix.NonEmptyString
          | default
          = ["operator", "brittonr"],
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
      let node_id =
        if std.record.has_field "node_id" cfg then cfg.node_id else args.machine_name
      in
      let self_node = std.record.get node_id cfg.cluster_nodes in
      let sorted_peer_ids =
        cfg.cluster_nodes
        |> std.record.fields
        |> std.array.filter (fun id => id != node_id)
        |> std.array.sort std.string.compare
      in
      let voter_iroh_peers =
        cfg.cluster_nodes
        |> std.record.to_array
        |> std.array.map (fun entry => { field = entry.value.endpoint_id, value = entry.field })
        |> std.record.from_array
      in
      let filtered_extra_iroh_peers =
        cfg.extra_iroh_peers
        |> std.record.to_array
        |> std.array.filter (fun entry => !(std.record.has_field entry.field voter_iroh_peers))
        |> std.record.from_array
      in
      let all_iroh_peers = voter_iroh_peers & filtered_extra_iroh_peers in
      let enrollment_path = "/etc/kiln/kiln-fleet-standby-enrollment.json" in
      let inventory_path = "/etc/kiln/kiln-fleet-standby-inventory.json" in
      let config_path = "/etc/kiln/kiln-fleet-standby.json" in
      let prepare_script_path = "/etc/kiln/kiln-fleet-standby-prepare.nu" in
      let enrollment_json =
        std.serialize
          'Json
          {
            repositories = cfg.enrolled_repositories,
            actors = cfg.enrolled_actors,
          }
        ++ "\n"
      in
      let inventory_json =
        std.serialize
          'Json
          {
            schema = "kiln.fleet-inventory.v1",
            backend = "hc",
            executable = "%{p."herdr-core"}/bin/hc",
            session = cfg.herdr_session,
            environment = {
              home = cfg.state_dir,
              path = "/run/current-system/sw/bin",
            },
            machines =
              (cfg.cluster_nodes |> std.record.fields |> std.array.sort std.string.compare)
              |> std.array.map (fun m =>
                let m_node = std.record.get m cfg.cluster_nodes in
                {
                  label = m,
                  herdr_machine = null,
                  ssh_target = "%{cfg.authority_operator}@%{m_node.lan_ipv4}",
                  worktree_root = "/home/%{cfg.authority_operator}/.local/state/kiln-fleet/worktrees",
                  repositories = {},
                  agents = [],
                }
              ),
          }
        ++ "\n"
      in
      let fleet_config_json =
        std.serialize
          'Json
          {
            schema = "kiln.fleet.v1",
            machine = node_id,
            listen = ["%{cfg.http_bind_address}:%{std.to_string self_node.api_port}"],
            transport_policy = cfg.transport_policy,
            iroh_listen = true,
            iroh_bind_addr = "%{self_node.lan_ipv4}:%{std.to_string self_node.iroh_rpc_port}",
            iroh_secret_key_path = cfg.iroh_secret_key_path,
            iroh_peers = all_iroh_peers,
            peers = {},
            operators = [cfg.preferred_leader],
            tailscale = "/run/current-system/sw/bin/tailscale",
            authority_operator = cfg.authority_operator,
            implementer = {
              database = "%{cfg.state_dir}/implementation.sqlite",
              enrollment = enrollment_path,
            },
            inventory = inventory_path,
            decision_group = "bots.general",
            dispatch = {
              enabled = false,
              kinds = [],
            },
          }
        ++ "\n"
      in
      let prepare_script = m%"
          #!%{p.nushell}/bin/nu
          # Prepare durable Raft state directory, validate standby config, and wait
          # for the host's direct LAN IPv4 address (zero-Tailscale).
          let state_dir = %{nu_quote cfg.raft_state_dir}
          let config_path = %{nu_quote config_path}
          let lan_ip = %{nu_quote self_node.lan_ipv4}

          mkdir $state_dir
          ^%{p."kiln-fleet"}/bin/kiln-fleet check-config --config $config_path

          for _ in 1..30 {
            let addrs = (^%{p.iproute2}/bin/ip -4 addr show | complete)
            if $addrs.exit_code == 0 and ($addrs.stdout | str contains $"($lan_ip)/") {
              break
            }
            sleep 1sec
          }
        "%
      in
      let peer_flags =
        sorted_peer_ids
        |> std.array.flat_map (fun peer_id =>
          let peer = std.record.get peer_id cfg.cluster_nodes in
          [
            "--cluster-peer",
            shell_arg "%{peer_id}=%{peer.lan_ipv4}:%{std.to_string peer.raft_port}",
          ]
        )
      in
      let peer_api_flags =
        sorted_peer_ids
        |> std.array.flat_map (fun peer_id =>
          let peer = std.record.get peer_id cfg.cluster_nodes in
          [
            "--cluster-peer-api",
            shell_arg "%{peer_id}=iroh://%{peer.endpoint_id}@%{peer.lan_ipv4}:%{std.to_string peer.iroh_rpc_port}",
          ]
        )
      in
      let load_credentials = [
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "cluster-key" cfg.cluster_key_secret_path).directive,
      ]
      in
      let unit_ordering =
        credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"]
      in
      let artifact_specs = [
        { path = cfg.cluster_key_secret_path, shared = true, secret = true },
      ]
      in
      let exec_start_args =
        [
          "%{p."kiln-fleet"}/bin/kiln-fleet",
          "run",
          "--config",
          shell_arg config_path,
          "--unified",
          "--cluster-node-id",
          shell_arg node_id,
          "--cluster-listen",
          shell_arg "%{self_node.lan_ipv4}:%{std.to_string self_node.raft_port}",
        ]
        @ peer_flags
        @ peer_api_flags
        @ [
          "--cluster-key-file",
          cfg.key_file,
          "--cluster-state-dir",
          shell_arg cfg.raft_state_dir,
          "--cluster-tick-ms",
          std.to_string cfg.tick_ms,
          "--cluster-preferred-leader",
          shell_arg cfg.preferred_leader,
        ]
        @ (if cfg.bootstrap then ["--cluster-bootstrap"] else [])
      in
      let udp_ports = [self_node.raft_port, self_node.iroh_rpc_port] in
      let tcp_ports = if cfg.raft_tcp_fallback then [self_node.raft_port] else [] in
      let firewall_out =
        if !cfg.open_firewall then
          {}
        else if std.record.has_field "lan_interface" cfg then
          {
            interfaces."%{cfg.lan_interface}" = {
              allowed_tcp_ports = tcp_ports,
              allowed_udp_ports = udp_ports,
            },
          }
        else
          {
            allowed_tcp_ports = tcp_ports,
            allowed_udp_ports = udp_ports,
          }
      in
      {
        output =
          {
            host = {
              packages = [p."kiln-fleet", p."herdr-core", p.nushell],
              users."%{cfg.service_user}" = {
                group = cfg.service_group,
                home = cfg.state_dir,
                description = "Kiln fleet orchestration",
              },
              groups."%{cfg.service_group}" = {},
              tmpfiles = [
                "d %{cfg.state_dir} 0711 %{cfg.service_user} %{cfg.service_group} -",
                "d %{cfg.raft_state_dir} 0700 %{cfg.service_user} %{cfg.service_group} -",
              ],
              files = {
                "kiln/kiln-fleet-standby-enrollment.json".text = enrollment_json,
                "kiln/kiln-fleet-standby-inventory.json".text = inventory_json,
                "kiln/kiln-fleet-standby.json".text = fleet_config_json,
                "kiln/kiln-fleet-standby-prepare.nu" = {
                  text = prepare_script,
                  mode = "0755",
                },
              },
              units."kiln-fleet.service" = {
                sections = {
                  Unit =
                    {
                      Description = "Kiln fleet HA Molten Raft standby voter (%{node_id})",
                      StartLimitIntervalSec = "0",
                    }
                    & unit_ordering,
                  Service = {
                    Type = "simple",
                    User = cfg.service_user,
                    Group = cfg.service_group,
                    StateDirectory = cfg.service_user,
                    StateDirectoryMode = "0711",
                    LoadCredential = load_credentials,
                    Environment = [
                      "MALLOC_ARENA_MAX=1",
                      "MALLOC_MMAP_THRESHOLD_=65536",
                      "MALLOC_TRIM_THRESHOLD_=131072",
                    ],
                    UMask = "0077",
                    NoNewPrivileges = "true",
                    RestrictSUIDSGID = "true",
                    LockPersonality = "true",
                    ExecStartPre = "%{p.nushell}/bin/nu --no-config-file %{prepare_script_path}",
                    ExecStart = std.string.join " " exec_start_args,
                    KillSignal = "SIGTERM",
                    TimeoutStopSec = "30s",
                    Restart = "always",
                    RestartSec = "5",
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
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        "herdr-core" = "/nix/store/00000000000000000000000000000000-herdr-core",
        iproute2 = "/nix/store/00000000000000000000000000000000-iproute2",
        "kiln-fleet" = "/nix/store/00000000000000000000000000000000-kiln-fleet",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run_output = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "kiln-fleet-cluster",
              role_name = 'host,
              instance_name = "kiln-fleet-cluster",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let run = fun machine overrides => (run_output machine overrides).host | onix.host.HostOutput in
      let aspen1_out = run_output "aspen1" {} in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let aspen3 = run "aspen3" { lan_interface = "enp191s0" } in
      let leader = run "britton-desktop" { bootstrap = true } in
      let cfg_a1 = std.deserialize 'Json aspen1.files."kiln/kiln-fleet-standby.json".text in
      let cfg_a3 = std.deserialize 'Json aspen3.files."kiln/kiln-fleet-standby.json".text in
      let unit_a1 = aspen1.units."kiln-fleet.service" in
      let exec_a1 = unit_a1.sections.Service.ExecStart in
      let exec_leader = leader.units."kiln-fleet.service".sections.Service.ExecStart in
      let aspen2_quorum = run "aspen2" { cluster_nodes | force = fleet.ha_cluster_nodes_aspen2 } in
      let cfg_a2 = std.deserialize 'Json aspen2_quorum.files."kiln/kiln-fleet-standby.json".text in
      let exec_a2 = aspen2_quorum.units."kiln-fleet.service".sections.Service.ExecStart in
      let single_node_cluster = {
        britton-desktop = default_cluster_nodes.britton-desktop,
      }
      in
      let two_node_cluster = {
        britton-desktop = default_cluster_nodes.britton-desktop,
        aspen1 = default_cluster_nodes.aspen1,
      }
      in
      let four_node_cluster = fleet.known_fleet_voters in
      let five_node_cluster =
        fleet.known_fleet_voters
        & {
          aspen4 = {
            lan_ipv4 = "192.168.1.134",
            endpoint_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            raft_port = 9420,
            iroh_rpc_port = 9421,
            api_port = 8095,
          },
        }
      in
      let dup_eid_cluster =
        default_cluster_nodes
        & {
          aspen3 = default_cluster_nodes.aspen3 & { endpoint_id | force = default_cluster_nodes.aspen1.endpoint_id },
        }
      in
      let dup_ip_cluster =
        default_cluster_nodes
        & {
          aspen3 = default_cluster_nodes.aspen3 & { lan_ipv4 | force = default_cluster_nodes.aspen1.lan_ipv4 },
        }
      in
      let plain_cfg = {
        service_user = "kiln-fleet",
        service_group = "kiln-fleet",
        authority_operator = "brittonr",
        herdr_session = "kiln",
        preferred_leader = "britton-desktop",
        bootstrap = false,
        tick_ms = 150,
        transport_policy = "iroh_only",
        http_bind_address = "127.0.0.1",
        state_dir = "/var/lib/kiln-fleet",
        raft_state_dir = "/var/lib/kiln-fleet/raft-state",
        iroh_secret_key_path = "/var/lib/kiln-fleet/iroh-secret.key",
        cluster_key_secret_path = "/run/artifacts/kiln-fleet-cluster-key/cluster.key",
        key_file = "%d/cluster-key",
        open_firewall = true,
        raft_tcp_fallback = false,
        cluster_nodes = default_cluster_nodes,
        extra_iroh_peers = default_extra_iroh_peers,
        enrolled_repositories = default_repositories,
        enrolled_actors = ["operator", "brittonr"],
      }
      in
      let ts_cluster =
        default_cluster_nodes
        & {
          aspen1 = default_cluster_nodes.aspen1 & { lan_ipv4 | force = "100.100.103.95" },
        }
      in
      [
        # Positive: standby voter config & unit on aspen1
        cfg_a1.schema == "kiln.fleet.v1",
        cfg_a1.machine == "aspen1",
        cfg_a1.transport_policy == "iroh_only",
        cfg_a1.listen == ["127.0.0.1:8096"],
        cfg_a1.iroh_listen == true,
        cfg_a1.iroh_bind_addr == "192.168.1.239:9421",
        cfg_a1.peers == {},
        cfg_a1.tailscale == "/run/current-system/sw/bin/tailscale",
        cfg_a1.dispatch.enabled == false,
        cfg_a3.listen == ["127.0.0.1:8095"],
        cfg_a3.iroh_bind_addr == "192.168.1.132:9421",
        unit_a1.wanted_by == ["multi-user.target"],
        unit_a1.sections.Unit.After == ["network-online.target"],
        !(std.array.elem "tailscaled.service" unit_a1.sections.Unit.After),
        unit_a1.sections.Service.Environment == [
          "MALLOC_ARENA_MAX=1",
          "MALLOC_MMAP_THRESHOLD_=65536",
          "MALLOC_TRIM_THRESHOLD_=131072",
        ],
        std.string.contains "--unified" exec_a1,
        std.string.contains "--cluster-node-id aspen1" exec_a1,
        std.string.contains "--cluster-listen 192.168.1.239:9420" exec_a1,
        std.string.contains "--cluster-peer aspen3=192.168.1.132:9420" exec_a1,
        std.string.contains "--cluster-peer britton-desktop=192.168.1.252:9420" exec_a1,
        std.string.contains "--cluster-peer-api britton-desktop=iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:9421" exec_a1,
        std.string.contains "--cluster-peer-api aspen3=iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:9421" exec_a1,
        std.string.contains "--cluster-key-file %d/cluster-key" exec_a1,
        !(std.string.contains "--secrets-kek-file" exec_a1),
        aspen1_out.artifacts."kiln-fleet-cluster-key".shared,
        aspen1_out.artifacts."kiln-fleet-cluster-key".files."cluster.key".secret,
        credentials.assert_no_dangling_credentials aspen1_out,
        std.string.contains "--cluster-preferred-leader britton-desktop" exec_a1,
        !(std.string.contains "--cluster-bootstrap" exec_a1),
        !(std.string.contains "100." exec_a1),
        std.string.contains "--cluster-bootstrap" exec_leader,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" aspen1.files."kiln/kiln-fleet-standby-prepare.nu".text,
        aspen1.firewall.allowed_tcp_ports == [],
        aspen1.firewall.allowed_udp_ports == [9420, 9421],
        aspen3.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        aspen3.firewall.interfaces.enp191s0.allowed_udp_ports == [9420, 9421],

        # Positive: HA 3-voter quorum with britton-desktop + aspen2 + aspen3 (aspen2 api_port 8096, zero extra_iroh_peers collision)
        cfg_a2.machine == "aspen2",
        cfg_a2.listen == ["127.0.0.1:8096"],
        cfg_a2.iroh_bind_addr == "192.168.1.130:9421",
        std.string.contains "--cluster-node-id aspen2" exec_a2,
        std.string.contains "--cluster-listen 192.168.1.130:9420" exec_a2,
        std.string.contains "--cluster-peer aspen3=192.168.1.132:9420" exec_a2,
        std.string.contains "--cluster-peer britton-desktop=192.168.1.252:9420" exec_a2,

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { cluster_nodes | force = fleet.ha_cluster_nodes_aspen2 }) "aspen2"),
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { cluster_nodes | force = five_node_cluster }) "aspen2"),
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { bootstrap | force = true }) "britton-desktop"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bootstrap | force = true }) "aspen1")
          "bootstrap may only be true on preferred_leader",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cluster_nodes | force = single_node_cluster }) "britton-desktop")
          "odd number >= 3",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cluster_nodes | force = two_node_cluster }) "aspen1")
          "odd number >= 3",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cluster_nodes | force = four_node_cluster }) "aspen1")
          "odd number >= 3",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cluster_nodes | force = dup_eid_cluster }) "aspen1")
          "endpoint_id values must be distinct",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cluster_nodes | force = dup_ip_cluster }) "aspen1")
          "lan_ipv4 addresses must be distinct",
        onix.testing.assert_error_contains
          (_validate_settings_impl plain_cfg "aspen2")
          "not declared in cluster_nodes",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { transport_policy | force = "dual_stack" }) "aspen1")
          "iroh_only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { http_bind_address | force = "0.0.0.0" }) "aspen1")
          "loopback-only HTTP",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lan_interface = "tailscale0" }) "aspen1")
          "forbids tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cluster_nodes | force = ts_cluster }) "aspen1")
          "RFC1918 direct LAN IPv4",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cluster_key_secret_path | force = "/run/secrets/vars/kiln-fleet-cluster-key/cluster.key" }) "aspen1")
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
