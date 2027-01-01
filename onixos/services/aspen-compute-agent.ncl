# Native OnixOS Aspen Liquid Compute Agent daemon (`aspen-compute-agent.service`).
#
# Publishes host compute capacity offers on a 2-second cadence to the Aspen
# Dataspace (`onix.mesh.compute.offers.v1`) and actuates compute reservations
# (`onix.mesh.lease.v1`) inside delegated cgroup v2 subtrees (`Delegate = "yes"`)
# with GPU/accelerator device group access (`video`, `render`).
#
# Parity target: `modules/aspen-fabric/compute-agent.nix`.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let compute_budget = import "../lib/compute-budget.ncl" in
  let is_valid_state_dir = fun v =>
    std.is_string v
    && std.string.length v > 1
    && std.string.is_match "^/[^\\s\\n\\r]+$" v
    && !(std.string.is_match "/$" v)
    && !(credentials.has_path_traversal v)
    && !(credentials.is_forbidden_secret_path v)
    && !(std.string.is_match "^/nix/store(/|$)" v)
  in
  let is_valid_compute_agent_bin = fun v =>
    std.is_string v
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(credentials.has_path_traversal v)
    && std.string.is_match "^/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+/bin/aspen-compute-agent$" v
  in
  let store_root_of_bin = fun bin_path =>
    let suffix = "/bin/aspen-compute-agent" in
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
  let parent_dir = fun path =>
    let parts = std.string.split "/" path in
    let n = std.array.length parts in
    if n <= 2 then
      "/"
    else
      std.string.join "/" (std.array.slice 0 (n - 1) parts)
  in
  let is_valid_offer_path = fun v =>
    is_valid_state_dir v
    && !(std.string.contains "//" v)
    && parent_dir v != "/"
  in
  let OfferPath =
    std.contract.custom (fun label value =>
      if is_valid_offer_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid offer_path '%{std.to_string value}': must be a normalized, non-root-parent, non-store, traversal-free absolute file path without '//', trailing '/', or /run/secrets"
        |> std.contract.blame
    )
  in
  let StandaloneComputeAgentBin =
    std.contract.custom (fun label value =>
      if is_valid_compute_agent_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid aspen_compute_agent_bin '%{std.to_string value}': expected /nix/store/<32-char-hash>-<name>/bin/aspen-compute-agent"
        |> std.contract.blame
    )
  in
  let FabricPortId = std.contract.from_predicate is_fabric_port_id in
  let LanInterface = std.contract.from_predicate is_valid_lan_interface in
  let AcceleratorSpec = {
    id | onix.NonEmptyString,
    kind | onix.NonEmptyString,
    runtime | onix.NonEmptyString,
    device | onix.NonEmptyString,
    vram_gib | std.number.Nat | default = 0,
    unified_memory | Bool | default = false,
  }
  in
  let PeerNode = {
    host | onix.NonEmptyString,
    lan_ipv4 | fleet.DirectLanIpv4,
    endpoint_id | fleet.LowerHex64,
    iroh_port | onix.Port | default = 9432,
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
    let has_bin = std.record.has_field "aspen_compute_agent_bin" cfg in
    let has_lan_interface = std.record.has_field "lan_interface" cfg in
    let has_self_lan = std.record.has_field "lan_ipv4" cfg in
    let has_self_endpoint = std.record.has_field "self_endpoint_id" cfg in
    let has_jobserver_fifo = std.record.has_field "jobserver_fifo_path" cfg in
    let has_chunk_affinity = std.record.has_field "chunk_affinity_enabled" cfg in
    let has_global_max_jobs = std.record.has_field "global_scheduler_max_jobs" cfg in
    let has_max_vcpus = std.record.has_field "max_vcpus" cfg in
    let has_manage_jobserver_dir = std.record.has_field "manage_jobserver_dir" cfg in
    let has_jobserver_group = std.record.has_field "jobserver_group" cfg in
    let has_join_jobserver_group = std.record.has_field "join_jobserver_group" cfg in
    let accel_ids = cfg.accelerators |> std.array.map (fun a => a.id) in
    let peer_hosts = cfg.peers |> std.array.map (fun peer => peer.host) in
    let peer_ips = cfg.peers |> std.array.map (fun peer => peer.lan_ipv4) in
    let peer_ids = cfg.peers |> std.array.map (fun peer => peer.endpoint_id) in
    if std.array.length present_forbidden > 0 then
      'Error {
        message = "aspen-compute-agent rejects inline secret fields: %{std.string.join ", " present_forbidden}",
      }
    else if has_bin && !(is_valid_compute_agent_bin cfg.aspen_compute_agent_bin) then
      'Error {
        message = "aspen-compute-agent invalid aspen_compute_agent_bin '%{std.to_string cfg.aspen_compute_agent_bin}': expected /nix/store/<32-char-hash>-<name>/bin/aspen-compute-agent",
      }
    else if !(is_valid_state_dir cfg.state_dir) then
      'Error {
        message = "aspen-compute-agent state_dir must be a non-root, non-store, traversal-free absolute path without /run/secrets",
      }
    else if !(is_valid_offer_path cfg.offer_path) then
      'Error {
        message = "aspen-compute-agent offer_path must be a normalized, non-root-parent, non-store, traversal-free absolute file path without '//' or /run/secrets",
      }
    else if cfg.publish_interval_seconds < 1 || cfg.publish_interval_seconds > 60 then
      'Error {
        message = "aspen-compute-agent publish_interval_seconds must be between 1 and 60",
      }
    else if !(std.array.elem "video" cfg.supplementary_groups) || !(std.array.elem "render" cfg.supplementary_groups) then
      'Error {
        message = "aspen-compute-agent supplementary_groups must include both 'video' and 'render'",
      }
    else if has_lan_interface && !(is_valid_lan_interface cfg.lan_interface) then
      'Error {
        message = "aspen-compute-agent lan_interface must be a physical LAN interface and never tailscale0",
      }
    else if has_self_lan && !(fleet.is_direct_lan_ipv4 cfg.lan_ipv4) then
      'Error {
        message = "aspen-compute-agent lan_ipv4 must be an RFC1918 direct-LAN IPv4 address",
      }
    else if has_self_lan && !has_lan_interface then
      'Error {
        message = "aspen-compute-agent lan_ipv4 requires lan_interface to scope the direct-LAN UDP firewall rule (global firewall openings are forbidden)",
      }
    else if has_self_endpoint && !(fleet.is_lower_hex64 cfg.self_endpoint_id) then
      'Error {
        message = "aspen-compute-agent self_endpoint_id must be a 64-character lowercase hex Ed25519 key",
      }
    else if fleet.has_duplicates accel_ids then
      'Error {
        message = "aspen-compute-agent accelerators id values must be unique",
      }
    else if std.array.any (fun peer => peer.host == machine_name) cfg.peers then
      'Error {
        message = "aspen-compute-agent peers must not include self host '%{machine_name}'",
      }
    else if fleet.has_duplicates peer_hosts then
      'Error {
        message = "aspen-compute-agent peers host names must be unique",
      }
    else if fleet.has_duplicates peer_ips then
      'Error {
        message = "aspen-compute-agent peers lan_ipv4 addresses must be unique",
      }
    else if fleet.has_duplicates peer_ids then
      'Error {
        message = "aspen-compute-agent peers endpoint_id values must be unique",
      }
    else if cfg.tasks_max <= 0 then
      'Error {
        message = "aspen-compute-agent tasks_max must be positive",
      }
    else if has_jobserver_fifo && !(compute_budget.is_valid_jobserver_fifo cfg.jobserver_fifo_path) then
      'Error {
        message = "aspen-compute-agent jobserver_fifo_path must be a clean absolute path under /run/<dir>/<name> without '..', whitespace, or /run/secrets",
      }
    else if has_chunk_affinity && !(std.is_bool cfg.chunk_affinity_enabled) then
      'Error {
        message = "aspen-compute-agent chunk_affinity_enabled must be a Bool",
      }
    else if has_global_max_jobs && !(std.is_number cfg.global_scheduler_max_jobs && std.number.is_integer cfg.global_scheduler_max_jobs && cfg.global_scheduler_max_jobs >= 1) then
      'Error {
        message = "aspen-compute-agent global_scheduler_max_jobs must be a positive integer (>= 1)",
      }
    else if has_max_vcpus && !(std.is_number cfg.max_vcpus && std.number.is_integer cfg.max_vcpus && cfg.max_vcpus >= 1) then
      'Error {
        message = "aspen-compute-agent max_vcpus must be a positive integer (>= 1)",
      }
    else if has_manage_jobserver_dir && !(std.is_bool cfg.manage_jobserver_dir) then
      'Error {
        message = "aspen-compute-agent manage_jobserver_dir must be a Bool",
      }
    else if has_jobserver_group && !(std.is_string cfg.jobserver_group && std.string.is_match "^[a-z_][a-z0-9_-]*$" cfg.jobserver_group) then
      'Error {
        message = "aspen-compute-agent jobserver_group must be a valid Unix group name",
      }
    else if has_join_jobserver_group && !(std.is_bool cfg.join_jobserver_group) then
      'Error {
        message = "aspen-compute-agent join_jobserver_group must be a Bool",
      }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/aspen-compute-agent",
        description = "Native OnixOS Aspen Liquid Compute offer publisher and cgroup v2 reservation actuator (`aspen-compute-agent.service`) with 2s publish cadence, Delegate=yes, and video/render device access.",
        categories = ["compute", "fleet", "aspen", "scheduler"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/aspen-fabric/compute-agent.nix; this module emits the native OnixOS systemd-host aspen-compute-agent.service unit and /etc/aspen-fabric/compute-agent.json.",
          },
        ],
      },
      packages = ["molten"],
      roles.host = {
        aspen_compute_agent_bin
          | doc "Optional pinned Nix store path to the standalone `aspen-compute-agent` binary (`/nix/store/<hash>-<name>/bin/aspen-compute-agent`)."
          | StandaloneComputeAgentBin
          | optional,
        user
          | doc "Dedicated system user running aspen-compute-agent.service."
          | onix.UnixName
          | default
          = "aspen-compute-agent",
        group
          | doc "Primary group owning /var/lib/aspen-compute-agent state."
          | onix.UnixName
          | default
          = "aspen-compute-agent",
        supplementary_groups
          | doc "Device access groups granted to aspen-compute-agent.service (must include video and render)."
          | Array onix.UnixName
          | default
          = ["video", "render"],
        state_dir
          | doc "Durable local state directory for compute offer leases and reservation receipts."
          | StateDirPath
          | default
          = "/var/lib/aspen-compute-agent",
        offer_path
          | doc "Runtime JSON path where live host compute offers are published for Kiln metrics ingestion (KILN_COMPUTE_OFFER_PATH)."
          | OfferPath
          | default
          = "/run/molten/compute-offer.v1.json",
        publish_interval_seconds
          | doc "Compute capacity offer publish cadence in seconds (1..=60, default 2)."
          | onix.PositiveInteger
          | default
          = 2,
        iroh_port
          | doc "Direct RFC1918 LAN UDP port for Aspen Compute Agent Iroh QUIC dataspace traffic."
          | onix.Port
          | default
          = 9432,
        dataspace_port
          | doc "Aspen Dataspace protocol port ID used to publish host compute offers."
          | FabricPortId
          | default
          = "onix.mesh.compute.offers.v1",
        lease_port
          | doc "Aspen Dataspace protocol port ID used to actuate compute reservations."
          | FabricPortId
          | default
          = "onix.mesh.lease.v1",
        role
          | doc "Logical compute role published in /etc/aspen-fabric/compute-agent.json."
          | onix.NonEmptyString
          | default
          = "generic-compute",
        memory_gib
          | doc "Host RAM hint in GiB advertised in /etc/aspen-fabric/compute-agent.json."
          | onix.PositiveInteger
          | default
          = 64,
        capabilities
          | doc "Declarative host compute capability tags advertised to Liquid Compute schedulers."
          | Array onix.NonEmptyString
          | default
          = [],
        accelerators
          | doc "Declarative per-host accelerator hardware hints (Tenstorrent, AMD ROCm, NVIDIA, Apple AGX)."
          | Array AcceleratorSpec
          | default
          = [],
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
          | doc "Direct-LAN Iroh peers participating in Aspen Liquid Compute."
          | Array PeerNode
          | default
          = [],
        memory_max
          | doc "Bounded systemd cgroup MemoryMax for the compute-agent supervisor process."
          | onix.NonEmptyString
          | default
          = "512M",
        tasks_max
          | doc "Bounded systemd cgroup TasksMax for the compute-agent supervisor."
          | onix.PositiveInteger
          | default
          = 256,
        jobserver_fifo_path
          | doc "Shared POSIX FIFO jobserver path for unified host-wide Mantle/compute scheduling (under /run/)."
          | compute_budget.JobserverFifoPath
          | default
          = compute_budget.default_jobserver_fifo,
        chunk_affinity_enabled
          | doc "Enable cache-coherent chunk affinity coordination with Mantle's GlobalBuildScheduler."
          | Bool
          | default
          = true,
        global_scheduler_max_jobs
          | doc "Host-wide GlobalBuildScheduler concurrency cap exported via MANTLE_GLOBAL_SCHEDULER_MAX_JOBS."
          | onix.PositiveInteger
          | default
          = compute_budget.aspen3_default_budget.mantle_max_jobs,
        max_vcpus
          | doc "Bounded vCPU budget allocated to the aspen-compute-agent plane (recorded in /etc/aspen-fabric/compute-agent.json and enforced by host HostComputeBudget)."
          | onix.PositiveInteger
          | default
          = compute_budget.aspen3_default_budget.compute_agent_max_vcpus,
        manage_jobserver_dir
          | doc "Whether this service emits the canonical systemd-tmpfiles rule for the shared jobserver runtime directory (enable on at most ONE unit per host to prevent tmpfiles collisions)."
          | Bool
          | default
          = false,
        jobserver_group
          | doc "Canonical Unix group owning the shared jobserver runtime directory when manage_jobserver_dir is true (and added to SupplementaryGroups when join_jobserver_group is true)."
          | onix.UnixName
          | default
          = compute_budget.default_jobserver_group,
        join_jobserver_group
          | doc "Automatically append jobserver_group (default 'wheel') to SupplementaryGroups and user extra_groups so aspen-compute-agent has rw access to the 0660 shared jobserver FIFO."
          | Bool
          | default
          = true,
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
        let has_bin = std.record.has_field "aspen_compute_agent_bin" cfg in
        let exec_bin =
          if has_bin then
            cfg.aspen_compute_agent_bin
          else
            "%{p.molten}/bin/aspen-compute-agent"
        in
        let host_packages =
          if has_bin then
            [store_root_of_bin cfg.aspen_compute_agent_bin]
          else
            [p.molten]
        in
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
        let eff_jobserver_fifo =
          if std.record.has_field "jobserver_fifo_path" cfg then
            cfg.jobserver_fifo_path
          else
            compute_budget.default_jobserver_fifo
        in
        let eff_chunk_affinity =
          if std.record.has_field "chunk_affinity_enabled" cfg then
            cfg.chunk_affinity_enabled
          else
            true
        in
        let eff_global_max_jobs =
          if std.record.has_field "global_scheduler_max_jobs" cfg then
            cfg.global_scheduler_max_jobs
          else
            compute_budget.aspen3_default_budget.mantle_max_jobs
        in
        let eff_max_vcpus =
          if std.record.has_field "max_vcpus" cfg then
            cfg.max_vcpus
          else
            compute_budget.aspen3_default_budget.compute_agent_max_vcpus
        in
        let eff_manage_jobserver_dir =
          if std.record.has_field "manage_jobserver_dir" cfg then
            cfg.manage_jobserver_dir
          else
            false
        in
        let eff_jobserver_group =
          if std.record.has_field "jobserver_group" cfg then
            cfg.jobserver_group
          else
            compute_budget.default_jobserver_group
        in
        let eff_join_jobserver_group =
          if std.record.has_field "join_jobserver_group" cfg then
            cfg.join_jobserver_group
          else
            true
        in
        let effective_supplementary_groups =
          fleet.dedup_strings (
            cfg.supplementary_groups
            @ (if eff_join_jobserver_group then [eff_jobserver_group] else [])
          )
        in
        let jobserver_rw_path = compute_budget.jobserver_read_write_path eff_jobserver_fifo in
        let scheduler_env =
          compute_budget.plane_scheduler_env_vars {
            global_scheduler_max_jobs = eff_global_max_jobs,
            jobserver_fifo_path = eff_jobserver_fifo,
            chunk_affinity_enabled = eff_chunk_affinity,
          }
        in
        let scheduler_env_list = compute_budget.env_record_to_systemd_list scheduler_env in
        let config_json =
          std.serialize 'Json {
            schema = "aspen.compute-agent.config.v1",
            node_id = "node:%{args.machine_name}",
            host = args.machine_name,
            role = cfg.role,
            state_dir = cfg.state_dir,
            offer_path = cfg.offer_path,
            publish_interval_seconds = cfg.publish_interval_seconds,
            scheduler = {
              jobserver_fifo_path = eff_jobserver_fifo,
              global_scheduler_max_jobs = eff_global_max_jobs,
              chunk_affinity_enabled = eff_chunk_affinity,
              compute_plane_budget_vcpus = eff_max_vcpus,
            },
            cgroup_v2 = {
              delegated = true,
              slice = "aspen-compute-agent.service",
            },
            device_groups = effective_supplementary_groups,
            hardware = {
              memory_gib = cfg.memory_gib,
              capabilities = cfg.capabilities,
              accelerators = cfg.accelerators,
            },
            dataspace = {
              transport = "iroh-direct-lan",
              offers_port = cfg.dataspace_port,
              lease_port = cfg.lease_port,
              listen_address = "%{listen_ip}:%{std.to_string cfg.iroh_port}",
              iroh_endpoint_id = self_eid,
              iroh_fleet_registry = "/etc/kiln/iroh-fleet.json",
              peers = peer_docs,
            },
          }
          ++ "\n"
        in
        let state_dir_opts =
          if cfg.state_dir == "/var/lib/aspen-compute-agent" then
            {
              StateDirectory = "aspen-compute-agent",
              StateDirectoryMode = "0750",
            }
          else
            {}
        in
        let offer_dir = parent_dir cfg.offer_path in
        let rw_paths =
          fleet.dedup_strings (
            [cfg.state_dir, "/run/molten", jobserver_rw_path]
            @ (if offer_dir == "/" then [] else [offer_dir])
          )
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
              extra_groups = effective_supplementary_groups,
              home = cfg.state_dir,
              description = "Aspen Liquid Compute offer publisher and reservation actuator",
            },
            groups."%{cfg.group}" = {},
            tmpfiles =
              [
                "d %{cfg.state_dir} 0750 %{cfg.user} %{cfg.group} -",
                "d /run/molten 0755 %{cfg.user} %{cfg.group} -",
              ]
              @ (
                if eff_manage_jobserver_dir then
                  compute_budget.jobserver_tmpfiles_entries_with_group eff_jobserver_fifo eff_jobserver_group
                else
                  []
              ),
            environment = {
              ASPEN_COMPUTE_AGENT_CONFIG = "/etc/aspen-fabric/compute-agent.json",
              ASPEN_COMPUTE_AGENT_STATE_DIR = cfg.state_dir,
              ASPEN_COMPUTE_OFFER_PATH = cfg.offer_path,
              KILN_COMPUTE_OFFER_PATH = cfg.offer_path,
            },
            files = {
              "aspen-fabric/compute-agent.json" = {
                text = config_json,
                mode = "0644",
              },
            },
            firewall = firewall_cfg,
            units."aspen-compute-agent.service" = {
              sections = {
                Unit = {
                  Description = "Aspen Liquid Compute offer publisher and cgroup v2 reservation actuator",
                  After = ["local-fs.target", "systemd-tmpfiles-setup.service", "network-online.target", "mantle-daemon.service"],
                  Wants = ["network-online.target"],
                  ConditionFileIsExecutable = exec_bin,
                },
                Service =
                  {
                    Type = "simple",
                    User = cfg.user,
                    Group = cfg.group,
                    SupplementaryGroups = effective_supplementary_groups,
                    Delegate = "yes",
                    RuntimeDirectory = "molten",
                    RuntimeDirectoryMode = "0755",
                    WorkingDirectory = cfg.state_dir,
                    Environment =
                      [
                        "KILN_COMPUTE_OFFER_PATH=%{cfg.offer_path}",
                        "ASPEN_COMPUTE_OFFER_PATH=%{cfg.offer_path}",
                      ]
                      @ scheduler_env_list,
                    ExecStart = std.string.join " " [
                      exec_bin,
                      "serve",
                      "--config",
                      "/etc/aspen-fabric/compute-agent.json",
                      "--state-dir",
                      fleet.shell_arg cfg.state_dir,
                      "--offer-path",
                      fleet.shell_arg cfg.offer_path,
                      "--interval-secs",
                      std.to_string cfg.publish_interval_seconds,
                    ],
                    Restart = "on-failure",
                    RestartSec = "5s",
                    TimeoutStopSec = "30s",
                    KillSignal = "SIGTERM",
                    UMask = "0022",
                    MemoryMax = cfg.memory_max,
                    TasksMax = std.to_string cfg.tasks_max,
                    NoNewPrivileges = "yes",
                    ProtectSystem = "strict",
                    ProtectHome = "yes",
                    PrivateTmp = "yes",
                    PrivateDevices = "no",
                    ProtectKernelTunables = "yes",
                    ProtectKernelModules = "yes",
                    ProtectControlGroups = "no",
                    InaccessiblePaths = ["/run/secrets"],
                    ReadWritePaths = rw_paths,
                    ReadOnlyPaths = ["/etc/aspen-fabric/compute-agent.json"],
                    RestrictSUIDSGID = "yes",
                    LockPersonality = "yes",
                    RestrictRealtime = "yes",
                    RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6", "AF_NETLINK"],
                    SystemCallArchitectures = "native",
                  }
                  & state_dir_opts,
              },
              wanted_by = ["multi-user.target"],
            },
          },
        },

    tests | not_exported =
      let base_cfg = {
        user = "aspen-compute-agent",
        group = "aspen-compute-agent",
        supplementary_groups = ["video", "render"],
        state_dir = "/var/lib/aspen-compute-agent",
        offer_path = "/run/molten/compute-offer.v1.json",
        publish_interval_seconds = 2,
        iroh_port = 9432,
        dataspace_port = "onix.mesh.compute.offers.v1",
        lease_port = "onix.mesh.lease.v1",
        role = "rdma-inference-voter",
        memory_gib = 128,
        capabilities = ["rocm", "vulkan", "unified-memory"],
        accelerators = [
          {
            id = "amd-strix-halo-0",
            kind = "amd-radeon-8060s",
            runtime = "rocm-vulkan",
            device = "/dev/dri/renderD128",
            vram_gib = 100,
            unified_memory = true,
          },
        ],
        lan_ipv4 = "192.168.1.239",
        lan_interface = "enp191s0",
        self_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
        peers = [
          {
            host = "britton-desktop",
            lan_ipv4 = "192.168.1.252",
            endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
            iroh_port = 9432,
          },
        ],
        memory_max = "512M",
        tasks_max = 256,
      }
      in
      let sample =
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-compute-agent",
              role_name = 'host,
              instance_name = "aspen-compute-agent",
              machine_name = "aspen1",
              settings = base_cfg,
              packages = {
                molten = "/nix/store/molten-pkg",
              },
            }
          )
        ).output.host
      in
      let cfg_doc = std.deserialize 'Json sample.files."aspen-fabric/compute-agent.json".text in
      let svc = sample.units."aspen-compute-agent.service".sections.Service in
      let standalone_bin = "/nix/store/0123456789abcdefghijklmnopqrstuv-aspen-compute-agent-0.1.0/bin/aspen-compute-agent" in
      let standalone_sample =
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-compute-agent",
              role_name = 'host,
              instance_name = "aspen-compute-agent",
              machine_name = "aspen1",
              settings = base_cfg & { aspen_compute_agent_bin = standalone_bin },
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
              service = "aspen-compute-agent",
              role_name = 'host,
              instance_name = "aspen-compute-agent",
              machine_name = "aspen1",
              settings = loopback_only_cfg,
              packages = {
                molten = "/nix/store/molten-pkg",
              },
            }
          )
        ).output.host
      in
      let custom_sched_sample =
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-compute-agent",
              role_name = 'host,
              instance_name = "aspen-compute-agent",
              machine_name = "aspen3",
              settings =
                base_cfg
                & {
                  jobserver_fifo_path = "/run/onix-sched/aspen3.fifo",
                  chunk_affinity_enabled = false,
                  global_scheduler_max_jobs = 12,
                  max_vcpus = 6,
                  manage_jobserver_dir = true,
                  join_jobserver_group = true,
                },
              packages = {
                molten = "/nix/store/molten-pkg",
              },
            }
          )
        ).output.host
      in
      let custom_sched_svc = custom_sched_sample.units."aspen-compute-agent.service".sections.Service in
      let custom_sched_doc = std.deserialize 'Json custom_sched_sample.files."aspen-fabric/compute-agent.json".text in
      let opt_out_jobserver_sample =
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-compute-agent",
              role_name = 'host,
              instance_name = "aspen-compute-agent",
              machine_name = "aspen1",
              settings = base_cfg & { join_jobserver_group = false },
              packages = {
                molten = "/nix/store/molten-pkg",
              },
            }
          )
        ).output.host
      in
      let opt_out_jobserver_svc = opt_out_jobserver_sample.units."aspen-compute-agent.service".sections.Service in
      let opt_out_jobserver_doc = std.deserialize 'Json opt_out_jobserver_sample.files."aspen-fabric/compute-agent.json".text in
      [
        cfg_doc.schema == "aspen.compute-agent.config.v1",
        cfg_doc.host == "aspen1",
        cfg_doc.offer_path == "/run/molten/compute-offer.v1.json",
        cfg_doc.publish_interval_seconds == 2,
        cfg_doc.scheduler.jobserver_fifo_path == "/run/mantle-scheduler/jobserver.fifo",
        cfg_doc.scheduler.global_scheduler_max_jobs == 8,
        cfg_doc.scheduler.chunk_affinity_enabled == true,
        cfg_doc.scheduler.compute_plane_budget_vcpus == 8,
        cfg_doc.cgroup_v2.delegated == true,
        cfg_doc.hardware.memory_gib == 128,
        std.array.length cfg_doc.hardware.accelerators == 1,
        svc.Delegate == "yes",
        svc.SupplementaryGroups == ["video", "render", "wheel"],
        sample.users."aspen-compute-agent".extra_groups == ["video", "render", "wheel"],
        opt_out_jobserver_svc.SupplementaryGroups == ["video", "render"],
        opt_out_jobserver_sample.users."aspen-compute-agent".extra_groups == ["video", "render"],
        !(std.array.elem "wheel" opt_out_jobserver_doc.device_groups),
        std.array.elem "systemd-tmpfiles-setup.service" sample.units."aspen-compute-agent.service".sections.Unit.After,
        std.array.elem "mantle-daemon.service" sample.units."aspen-compute-agent.service".sections.Unit.After,
        svc.RuntimeDirectory == "molten",
        svc.RuntimeDirectoryMode == "0755",
        svc.ProtectControlGroups == "no",
        svc.PrivateDevices == "no",
        std.array.elem "-/run/mantle-scheduler" svc.ReadWritePaths,
        !(std.array.elem "/run/mantle-scheduler" svc.ReadWritePaths),
        !(std.array.elem "d /run/mantle-scheduler 2775 root wheel -" sample.tmpfiles),
        !(std.array.elem "z /run/mantle-scheduler 2775 root wheel -" sample.tmpfiles),
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/mantle-scheduler/jobserver.fifo" svc.Environment,
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=8" svc.Environment,
        std.array.elem "MANTLE_CHUNK_AFFINITY_ENABLED=1" svc.Environment,
        !(std.array.any (fun e => std.string.contains "ONIX_COMPUTE_PLANE_BUDGET_VCPUS" e) svc.Environment),
        std.array.elem "-/run/onix-sched" custom_sched_svc.ReadWritePaths,
        std.array.elem "d /run/onix-sched 2775 root wheel -" custom_sched_sample.tmpfiles,
        std.array.elem "z /run/onix-sched 2775 root wheel -" custom_sched_sample.tmpfiles,
        custom_sched_svc.SupplementaryGroups == ["video", "render", "wheel"],
        custom_sched_sample.users."aspen-compute-agent".extra_groups == ["video", "render", "wheel"],
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/onix-sched/aspen3.fifo" custom_sched_svc.Environment,
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=12" custom_sched_svc.Environment,
        std.array.elem "MANTLE_CHUNK_AFFINITY_ENABLED=0" custom_sched_svc.Environment,
        !(std.array.any (fun e => std.string.contains "ONIX_COMPUTE_PLANE_BUDGET_VCPUS" e) custom_sched_svc.Environment),
        custom_sched_doc.scheduler.jobserver_fifo_path == "/run/onix-sched/aspen3.fifo",
        custom_sched_doc.scheduler.chunk_affinity_enabled == false,
        std.string.contains "--offer-path /run/molten/compute-offer.v1.json" svc.ExecStart,
        std.string.contains "--interval-secs 2" svc.ExecStart,
        sample.units."aspen-compute-agent.service".wanted_by == ["multi-user.target"],
        sample.firewall.allowed_tcp_ports == [],
        sample.firewall.allowed_udp_ports == [],
        sample.firewall.interfaces.enp191s0.allowed_udp_ports == [9432],
        loopback_only_sample.firewall.allowed_tcp_ports == [],
        loopback_only_sample.firewall.allowed_udp_ports == [],
        standalone_sample.packages == ["/nix/store/0123456789abcdefghijklmnopqrstuv-aspen-compute-agent-0.1.0"],
        std.string.contains standalone_bin standalone_sample.units."aspen-compute-agent.service".sections.Service.ExecStart,
        onix.testing.assert_error_contains
          (_validate_settings_impl (std.record.remove "lan_interface" base_cfg) "aspen1")
          "requires lan_interface",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { token = "secret" }) "aspen1")
          "rejects inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { lan_interface | force = "tailscale0" }) "aspen1")
          "never tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { supplementary_groups | force = ["video"] }) "aspen1")
          "both 'video' and 'render'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { state_dir | force = "/nix/store/bad" }) "aspen1")
          "non-store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { offer_path | force = "/run/secrets/offer.json" }) "aspen1")
          "without '//' or /run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { offer_path | force = "/compute-offer.v1.json" }) "aspen1")
          "non-root-parent",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { offer_path | force = "///compute-offer.v1.json" }) "aspen1")
          "non-root-parent",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { publish_interval_seconds | force = 0 }) "aspen1")
          "between 1 and 60",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { jobserver_fifo_path = "/tmp/jobserver.fifo" }) "aspen1")
          "under /run/<dir>/<name>",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { jobserver_fifo_path = "/run/mantle-scheduler/../escape.fifo" }) "aspen1")
          "under /run/<dir>/<name>",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_cfg & { global_scheduler_max_jobs = 0 }) "aspen1")
          "positive integer",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                base_cfg
                & {
                  peers | force = [
                    {
                      host = "aspen1",
                      lan_ipv4 = "192.168.1.239",
                      endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
                    },
                  ],
                }
              )
              "aspen1"
          )
          "must not include self host",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
