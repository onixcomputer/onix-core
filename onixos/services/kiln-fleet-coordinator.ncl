# Native Zero-Nix OnixOS `systemd-host` Kiln Fleet Coordinator, Headless Herdr
# (`agents.slice`), and Continuous Self-CI Worker Daemon (`kiln/ci-shadow`).
#
# Parity target:
#   - modules/kiln-fleet/coordinator.nix
#   - modules/kiln-fleet/worker-daemon.nix
#   - machines/britton-desktop/configuration.nix (`herdr-kiln.service` in
#     `agents.slice`, `kiln-fleet.service` control-plane `MemoryLow`/`CPUWeight`,
#     3-node Molten Raft HA genesis bootstrap, `workerDaemon` shadow publisher)
#
# Zero-Nix / zero-Clan-vars invariants:
#   - Zero `nix` / `nix-store` packages or runtime invocations.
#   - Default `credentials_mode = 'socket` binds secrets over systemd
#     `LoadCredential=<id>:/run/onix-creds/socket` (Aspen Vault /
#     `onix-creds-agent.socket`) with ZERO Clan `vars/` artifacts.
#   - Pure Nickel + Nushell helpers (zero Bash/POSIX shell wrappers).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let slug_for = fun name => std.string.replace "/" "__" name in
  let is_direct_lan_ipv4 = fun address =>
    std.is_string address
    && address != "0.0.0.0"
    && !(std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}$" address)
    && (
      std.string.is_match "^192\\.168\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
      || std.string.is_match "^10\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
      || std.string.is_match "^172\\.(1[6-9]|2[0-9]|3[0-1])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" address
    )
  in
  let is_lower_hex64 = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{64}$" v
  in
  let is_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r]*$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_owner_repo = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$" v
  in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[ \\t\\r\\n'\"].*" v)
  in
  let DirectLanIpv4 = std.contract.from_predicate is_direct_lan_ipv4 in
  let LowerHex64 = std.contract.from_predicate is_lower_hex64 in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let OwnerRepo = std.contract.from_predicate is_owner_repo in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let LoopbackOnly = std.contract.from_predicate (fun v => v == "127.0.0.1") in
  let IrohOnlyPolicy = std.contract.from_predicate (fun v => v == "iroh_only") in

  let VoterNode = {
    lan_ipv4 | DirectLanIpv4,
    endpoint_id | LowerHex64,
    raft_port | onix.Port | default = 9420,
    iroh_rpc_port | onix.Port | default = 9421,
    api_port | onix.Port | default = 8095,
  }
  in
  let AgentHostSpec = {
    herdr_machine | String | default = "",
    ssh_target | SafeToken,
    worktree_root | AbsolutePath,
    agent_slots | onix.PositiveInteger | default = 2,
    agent_kind | SafeToken | default = "omp",
  }
  in
  let ObservedRepoSpec = {
    project | SafeToken,
    checkout | AbsolutePath,
    cairn_policy | String | default = "",
    github_id | std.number.Nat | default = 0,
  }
  in
  let WorkerDaemonSpec = {
    enable | Bool | default = true,
    profile_path | AbsolutePath | default = "/home/brittonr/.config/kiln/web-service/worker-v2.json",
    identity | LowerHex64 | default = "dcf18ce5525a695c133f3f4db6e5ffe48809d9652ce889779b40c7e244a4b72e",
    poll_ms | onix.PositiveInteger | default = 2000,
    max_jobs | std.number.Nat | default = 0,
    graceful_shutdown_seconds | onix.PositiveInteger | default = 60,
    work_dir | AbsolutePath | default = "/home/brittonr/git/.kiln-web-service",
    extra_read_write_paths | Array AbsolutePath | default = [
      "/home/brittonr/git/.kiln-web-service",
      "/home/brittonr/.cargo-target",
    ],
    shadow_enable | Bool | default = true,
    shadow_only | Bool | default = true,
    watch_ref | String | default = "refs/heads/main",
    shadow_repository | OwnerRepo | default = "OnixResearch/kiln",
    developer_profile_path | AbsolutePath | default = "/home/brittonr/.config/kiln/web-service/developer.json",
    developer_identity | LowerHex64 | default = "307fb975aa2b2752812aff228918f2db52380cc62c5e5751fc1a2fccbd16b5b2",
    shadow_token_path | credentials.NonStoreSecretPath | default = "/home/brittonr/.config/kiln/web-service/credentials/github-shadow.token",
  }
  in

  let default_cluster_nodes = {
    britton-desktop = {
      lan_ipv4 = "192.168.1.252",
      endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
      raft_port = 9420,
      iroh_rpc_port = 9421,
      api_port = 8095,
    },
    aspen1 = {
      lan_ipv4 = "192.168.1.239",
      endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
      raft_port = 9420,
      iroh_rpc_port = 9421,
      api_port = 8096,
    },
    aspen3 = {
      lan_ipv4 = "192.168.1.132",
      endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
      raft_port = 9420,
      iroh_rpc_port = 9421,
      api_port = 8095,
    },
  }
  in
  let default_extra_iroh_peers = {
    "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa" = "aspen2",
  }
  in
  let default_tailscale_peers = {
    "britton-desktop.bison-tailor.ts.net." = "britton-desktop",
    "aspen3-1.bison-tailor.ts.net." = "aspen3",
    "aspen1.bison-tailor.ts.net." = "aspen1",
    "aspen2-1.bison-tailor.ts.net." = "aspen2",
  }
  in
  let default_agent_hosts = {
    britton-desktop = {
      herdr_machine = "",
      ssh_target = "brittonr@localhost",
      worktree_root = "/home/brittonr/.local/state/kiln-fleet/worktrees",
      agent_slots = 2,
      agent_kind = "omp",
    },
    aspen3 = {
      herdr_machine = "aspen3",
      ssh_target = "brittonr@aspen3-1",
      worktree_root = "/home/brittonr/.local/state/kiln-fleet/worktrees",
      agent_slots = 2,
      agent_kind = "omp",
    },
    aspen1 = {
      herdr_machine = "aspen1",
      ssh_target = "brittonr@aspen1.local",
      worktree_root = "/home/brittonr/.local/state/kiln-fleet/worktrees",
      agent_slots = 2,
      agent_kind = "omp",
    },
    aspen2 = {
      herdr_machine = "aspen2",
      ssh_target = "brittonr@100.82.25.30",
      worktree_root = "/home/brittonr/.local/state/kiln-fleet/worktrees",
      agent_slots = 2,
      agent_kind = "omp",
    },
  }
  in
  let default_dispatch_repositories = {
    "brittonr/kiln-fleet-sandbox" = {
      britton-desktop = "/home/brittonr/git/kiln-fleet-sandbox",
      aspen3 = "/home/brittonr/git/kiln-fleet-sandbox",
    },
    "OnixResearch/kiln" = {
      britton-desktop = "/home/brittonr/git/OnixResearch/kiln",
      aspen3 = "/home/brittonr/git/OnixResearch/kiln",
      aspen1 = "/home/brittonr/git/OnixResearch/kiln",
      aspen2 = "/home/brittonr/git/OnixResearch/kiln",
    },
    "OnixResearch/cairn" = {
      britton-desktop = "/home/brittonr/git/OnixResearch/cairn",
      aspen3 = "/home/brittonr/git/OnixResearch/cairn",
    },
    "OnixResearch/lattice" = {
      britton-desktop = "/home/brittonr/git/OnixResearch/lattice",
      aspen3 = "/home/brittonr/git/OnixResearch/lattice",
    },
    "OnixResearch/mantle" = {
      britton-desktop = "/home/brittonr/git/OnixResearch/mantle",
      aspen3 = "/home/brittonr/git/OnixResearch/mantle",
      aspen2 = "/home/brittonr/git/OnixResearch/mantle",
    },
    "OnixResearch/mneme" = {
      britton-desktop = "/home/brittonr/git/OnixResearch/mneme",
      aspen3 = "/home/brittonr/git/OnixResearch/mneme",
    },
  }
  in
  let default_observed_repositories = {
    "OnixResearch/kiln" = {
      project = "kiln",
      checkout = "/home/brittonr/git/OnixResearch/kiln",
      cairn_policy = "cairn-policy/generated/cairn-policy.json",
      github_id = 1421187104,
    },
    "OnixResearch/mantle" = {
      project = "mantle",
      checkout = "/home/brittonr/git/OnixResearch/mantle",
      cairn_policy = "",
      github_id = 1201634195,
    },
    "OnixResearch/mneme" = {
      project = "mneme",
      checkout = "/home/brittonr/git/OnixResearch/mneme",
      cairn_policy = "",
      github_id = 1453167197,
    },
    "OnixResearch/lattice" = {
      project = "lattice",
      checkout = "/home/brittonr/git/OnixResearch/lattice",
      cairn_policy = "",
      github_id = 1310001165,
    },
    "OnixResearch/valence" = {
      project = "valence",
      checkout = "/home/brittonr/git/OnixResearch/valence",
      cairn_policy = "",
      github_id = 1292615383,
    },
    "OnixResearch/cairn" = {
      project = "cairn",
      checkout = "/home/brittonr/git/OnixResearch/cairn",
      cairn_policy = "cairn-policy/generated/cairn-policy.json",
      github_id = 1242548311,
    },
    "OnixResearch/noble-lang" = {
      project = "noble-lang",
      checkout = "/home/brittonr/git/OnixResearch/noble-lang",
      cairn_policy = "",
      github_id = 1375233933,
    },
    "OnixResearch/octet" = {
      project = "octet",
      checkout = "/home/brittonr/git/OnixResearch/octet",
      cairn_policy = "",
      github_id = 1189448989,
    },
    "OnixResearch/bounded-exec" = {
      project = "bounded-exec",
      checkout = "/home/brittonr/git/OnixResearch/bounded-exec",
      cairn_policy = "",
      github_id = 1310004939,
    },
    "OnixResearch/onix-artifact" = {
      project = "onix-artifact",
      checkout = "/home/brittonr/git/OnixResearch/artifact",
      cairn_policy = "",
      github_id = 1305844778,
    },
    "onixcomputer/onix-core" = {
      project = "onix-core",
      checkout = "/home/brittonr/git/onix-core",
      cairn_policy = "",
      github_id = 1022760605,
    },
    "onixcomputer/onix-modules" = {
      project = "onixos",
      checkout = "/home/brittonr/git/OnixResearch/onixos",
      cairn_policy = "",
      github_id = 1198850128,
    },
    "brittonr/aspen" = {
      project = "aspen",
      checkout = "/home/brittonr/git/OnixResearch/aspen",
      cairn_policy = "",
      github_id = 816931615,
    },
  }
  in

  let dedup_strings = fun xs =>
    xs
    |> std.array.fold_left
      (fun acc x => if std.array.elem x acc then acc else acc @ [x])
      []
  in
  let has_duplicates = fun xs =>
    std.array.length (dedup_strings xs) != std.array.length xs
  in
  let _validate_settings_impl = fun cfg machine_name =>
    let node_id = if cfg.node_id != "" then cfg.node_id else machine_name in
    let voter_names = std.record.fields cfg.cluster_nodes in
    let voter_count = std.array.length voter_names in
    let voter_vals = std.record.values cfg.cluster_nodes in
    let voter_ips = voter_vals |> std.array.map (fun n => n.lan_ipv4) in
    let voter_ids = voter_vals |> std.array.map (fun n => n.endpoint_id) in
    if cfg.cluster_enable && voter_count != 3 && voter_count != 5 then
      'Error { message = "kiln-fleet-coordinator requires 3 or 5 Molten Raft voters when cluster_enable is true" }
    else if !(std.record.has_field node_id cfg.cluster_nodes) then
      'Error { message = "kiln-fleet-coordinator node_id '%{node_id}' is not declared in cluster_nodes" }
    else if cfg.transport_policy != "iroh_only" then
      'Error { message = "kiln-fleet-coordinator requires transport_policy = \"iroh_only\"" }
    else if cfg.http_bind_address != "127.0.0.1" then
      'Error { message = "kiln-fleet-coordinator requires loopback-only http_bind_address = \"127.0.0.1\"" }
    else if cfg.lan_interface == "tailscale0" then
      'Error { message = "kiln-fleet-coordinator forbids tailscale0 as lan_interface (direct LAN underlay only)" }
    else if has_duplicates voter_ips then
      'Error { message = "kiln-fleet-coordinator voter lan_ipv4 addresses must be distinct" }
    else if has_duplicates voter_ids then
      'Error { message = "kiln-fleet-coordinator voter endpoint_id values must be distinct" }
    else if cfg.cluster_tick_ms < 10 || cfg.cluster_tick_ms > 2000 then
      'Error { message = "kiln-fleet-coordinator cluster_tick_ms must be between 10 and 2000" }
    else if cfg.cluster_enable && !(std.record.has_field cfg.preferred_leader cfg.cluster_nodes) then
      'Error { message = "kiln-fleet-coordinator preferred_leader '%{cfg.preferred_leader}' must be a declared voter" }
    else if cfg.cluster_bootstrap && node_id != cfg.preferred_leader then
      'Error { message = "kiln-fleet-coordinator cluster_bootstrap may only be true on preferred_leader '%{cfg.preferred_leader}'" }
    else if cfg.worker_daemon.shadow_only && !(cfg.worker_daemon.shadow_enable) then
      'Error { message = "kiln-fleet-coordinator worker_daemon.shadow_only requires shadow_enable = true" }
    else if cfg.worker_daemon.watch_ref != "" && (!(cfg.worker_daemon.shadow_only) || !(std.string.is_match "^refs/" cfg.worker_daemon.watch_ref)) then
      'Error { message = "kiln-fleet-coordinator worker_daemon.watch_ref requires shadow_only = true and must start with refs/" }
    else
      'Ok
  in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/kiln-fleet-coordinator",
        description = "Zero-Nix native OnixOS primary Kiln Fleet coordinator (3-node Molten Raft HA, iroh_only direct LAN), headless herdr-kiln in agents.slice, Cairn/GitHub intake + spec-sync timers, and kiln-worker-daemon shadow CI publisher.",
        categories = ["fleet", "agents", "consensus", "kiln", "ci"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host units, pure Nushell wrappers/timers, sudoers.d drop-in, and direct LAN UDP firewall openings for the primary Kiln Fleet coordinator.",
          },
        ],
      },
      packages = [
        "acl",
        "b3sum",
        "coreutils",
        "curl",
        "git",
        "gnutar",
        "herdr",
        "herdr-core",
        "iproute2",
        "iroh-news",
        "kiln",
        "kiln-branchfs-fuse",
        "kiln-cairn-intake",
        "kiln-fleet",
        "kiln-web-service",
        "nushell",
        "openssh",
        "slurm",
        "tailscale",
        "util-linux-bin=util-linux.bin",
      ],
      roles.host = {
        node_id
          | doc "Explicit coordinator voter ID (defaults to machine_name when empty)."
          | String
          | default
          = "",
        service_user
          | doc "Dedicated unprivileged account owning the Kiln coordinator ledger and bare repositories."
          | onix.UnixName
          | default
          = "kiln-fleet",
        agent_user
          | doc "Account running headless herdr-kiln, dispatched agents, Slurm jobs, and worker-daemon."
          | onix.UnixName
          | default
          = "brittonr",
        agent_group
          | doc "Primary group for agent_user."
          | onix.UnixName
          | default
          = "brittonr",
        agent_uid
          | doc "Numeric UID of agent_user (used for XDG_RUNTIME_DIR and verifier worker_uid isolation)."
          | std.number.Nat
          | default
          = 1555,
        agent_home
          | doc "Home directory of agent_user."
          | AbsolutePath
          | default
          = "/home/brittonr",
        login_shell
          | doc "Login shell launched inside headless herdr panes."
          | AbsolutePath
          | default
          = "/run/current-system/sw/bin/fish",
        herdr_session
          | doc "Headless herdr session name reserved for Kiln-dispatched agents."
          | SafeToken
          | default
          = "kiln",
        agents_slice
          | doc "Bounded systemd slice running herdr-kiln and kiln-worker-daemon."
          | SafeToken
          | default
          = "agents.slice",
        state_dir
          | doc "Persistent coordinator state directory (/var/lib/kiln-fleet)."
          | AbsolutePath
          | default
          = "/var/lib/kiln-fleet",
        lan_interface
          | doc "Physical LAN interface opening UDP Iroh RPC (:9421) and Molten Raft (:9420) ports (never tailscale0)."
          | SafeToken
          | default
          = "enp13s0",
        transport_policy
          | doc "Fleet RPC transport policy (must remain iroh_only)."
          | IrohOnlyPolicy
          | default
          = "iroh_only",
        http_bind_address
          | doc "Local coordinator HTTP API bind host (loopback-only)."
          | LoopbackOnly
          | default
          = "127.0.0.1",
        console_url
          | doc "Kiln Factory console URL advertised by coordinator."
          | onix.NonEmptyString
          | default
          = "https://britton-desktop.bison-tailor.ts.net:9443",
        swarm_server
          | doc "Swarm news hostname mirrored by the coordinator."
          | SafeToken
          | default
          = "swarm.blr.dev",
        swarm_server_endpoint_id
          | doc "Optional Iroh EndpointId for swarm-news direct transport."
          | String
          | default
          = "",
        slurm_cluster
          | doc "Slurm cluster name integrated with Kiln Fleet."
          | SafeToken
          | default
          = "onix-fleet",
        slurm_default_partition
          | doc "Default Slurm partition for Kiln job submission."
          | SafeToken
          | default
          = "fleet",
        slurm_allowed_partitions
          | doc "Allowed Slurm partitions."
          | Array SafeToken
          | default
          = ["fleet", "cpu", "gpu"],
        slurm_conf_path
          | doc "Path to slurm.conf."
          | AbsolutePath
          | default
          = "/etc/slurm/slurm.conf",
        slurm_work_dir
          | doc "Shared Slurm working directory."
          | AbsolutePath
          | default
          = "/home/brittonr/.local/state/slurm-jobs",
        slurm_max_cpus | onix.PositiveInteger | default = 32,
        slurm_max_memory_mb | onix.PositiveInteger | default = 49152,
        slurm_max_gpus | std.number.Nat | default = 2,
        slurm_max_time_limit_minutes | onix.PositiveInteger | default = 240,
        slurm_max_in_flight | onix.PositiveInteger | default = 8,
        enrolled_actors
          | doc "Actors enrolled in the Kiln implementation ledger."
          | Array SafeToken
          | default
          = ["operator", "brittonr"],
        cluster_enable
          | doc "Enable 3-node Molten Raft HA unified coordinator mode."
          | Bool
          | default
          = true,
        cluster_bootstrap
          | doc "Bootstrap genesis Raft cluster (only valid on preferred_leader)."
          | Bool
          | default
          = true,
        preferred_leader
          | doc "Preferred Molten Raft leader node ID."
          | SafeToken
          | default
          = "britton-desktop",
        cluster_tick_ms
          | doc "Molten Raft tick interval in milliseconds (10..=2000)."
          | onix.PositiveInteger
          | default
          = 100,
        cluster_state_dir
          | doc "Persistent Molten Raft WAL/snapshot state directory."
          | AbsolutePath
          | default
          = "/var/lib/kiln-fleet/raft",
        cluster_nodes
          | doc "Static Molten Raft voter map (3 or 5 nodes) on direct RFC1918 LAN."
          | { _ : VoterNode }
          | default
          = default_cluster_nodes,
        extra_iroh_peers
          | doc "Additional non-voter Ed25519 Iroh EndpointId -> machine label allowlist."
          | { _ : SafeToken }
          | default
          = default_extra_iroh_peers,
        tailscale_peers
          | doc "Legacy Tailscale FQDN -> machine label map for fleet.json compatibility."
          | { _ : SafeToken }
          | default
          = default_tailscale_peers,
        agent_hosts
          | doc "Agent host inventory for herdr dispatch, pressure probes, and spec-sync."
          | { _ : AgentHostSpec }
          | default
          = default_agent_hosts,
        dispatch_repositories
          | doc "Enrolled dispatch repositories mapped to host -> checkout path."
          | { _ : { _ : AbsolutePath } }
          | default
          = default_dispatch_repositories,
        observed_repositories
          | doc "Enrolled observed repositories for Cairn snapshot intake and GitHub issue polling."
          | { _ : ObservedRepoSpec }
          | default
          = default_observed_repositories,
        worker_daemon
          | doc "Continuous kiln-web-service worker-daemon + GitHub kiln/ci-shadow publisher settings."
          | WorkerDaemonSpec
          | default
          = {},
        credentials_mode
          | doc "Credential delivery mode: 'socket (default, zero Clan vars via onix-creds-agent.socket) or 'artifact."
          | credentials.CredentialsMode
          | default
          = 'socket,
        credentials_socket
          | doc "AF_UNIX credential socket path when credentials_mode == 'socket."
          | credentials.SocketPath
          | default
          = "/run/onix-creds/socket",
        iroh_key_file
          | doc "Host Ed25519 Iroh secret key file path."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/kiln-fleet/iroh-secret.key",
        cluster_key_path
          | doc "Shared Molten Raft cluster HMAC secret path (used in 'artifact mode or local override)."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/kiln-fleet/credentials/cluster.key",
        ssh_key_path
          | doc "Coordinator SSH private key path for git-upload-pack capture."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/kiln-fleet/credentials/id_ed25519",
        swarm_secret_key_path
          | doc "Swarm news Iroh identity key path for the kiln service account."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/kiln-fleet/credentials/swarm-secret.key",
        swarm_password_path
          | doc "Swarm news password file path for the kiln service account."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/kiln-fleet/credentials/swarm-password",
        github_token_path
          | doc "Optional read-only GitHub PAT path for kiln-fleet-github-poll."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/kiln-fleet/credentials/github-token",
        memory_low
          | doc "Control-plane cgroup MemoryLow reservation for kiln-fleet.service."
          | onix.NonEmptyString
          | default
          = "1G",
        cpu_weight
          | doc "Control-plane cgroup CPUWeight for kiln-fleet.service."
          | onix.PositiveInteger
          | default
          = 200,
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _checked =
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let node_id = if cfg.node_id != "" then cfg.node_id else args.machine_name in
      let self_node = std.record.get node_id cfg.cluster_nodes in
      let is_socket_mode = cfg.credentials_mode == 'socket in
      let agent_runtime_dir = "/run/user/%{std.to_string cfg.agent_uid}" in
      let swarm_from = "kiln on %{node_id} <kiln@swarm.local>" in
      let coordinator_iroh_url = "iroh://%{self_node.endpoint_id}@%{self_node.lan_ipv4}:%{std.to_string self_node.iroh_rpc_port}" in

      let sorted_voter_ids =
        cfg.cluster_nodes
        |> std.record.fields
        |> std.array.sort std.string.compare
      in
      let peer_voter_ids =
        sorted_voter_ids |> std.array.filter (fun id => id != node_id)
      in
      let iroh_peers_from_voters =
        sorted_voter_ids
        |> std.array.map (fun id =>
          let node = std.record.get id cfg.cluster_nodes in
          { field = node.endpoint_id, value = id }
        )
        |> std.record.from_array
      in
      let iroh_peers_map = iroh_peers_from_voters & cfg.extra_iroh_peers in

      let dispatch_repo_names =
        cfg.dispatch_repositories |> std.record.fields |> std.array.sort std.string.compare
      in
      let observed_repo_names =
        cfg.observed_repositories |> std.record.fields |> std.array.sort std.string.compare
      in
      let all_enrolled_repos =
        (dispatch_repo_names @ observed_repo_names)
        |> std.array.map std.string.lowercase
        |> dedup_strings
        |> std.array.sort std.string.compare
      in
      let agent_host_names =
        cfg.agent_hosts |> std.record.fields |> std.array.sort std.string.compare
      in

      let enrollment_json =
        std.serialize 'Json {
          repositories = all_enrolled_repos,
          actors = cfg.enrolled_actors,
        }
      in
      let inventory_machines =
        agent_host_names
        |> std.array.map (fun hname =>
          let hspec = std.record.get hname cfg.agent_hosts in
          let repo_map =
            dispatch_repo_names
            |> std.array.flat_map (fun rname =>
              let checkouts = std.record.get rname cfg.dispatch_repositories in
              if std.record.has_field hname checkouts then
                [{ field = rname, value = std.record.get hname checkouts }]
              else
                []
            )
            |> std.record.from_array
          in
          {
            label = hname,
            herdr_machine = if hspec.herdr_machine == "" then null else hspec.herdr_machine,
            ssh_target = hspec.ssh_target,
            worktree_root = hspec.worktree_root,
            repositories = repo_map,
            agents = [
              {
                kind = hspec.agent_kind,
                slots = hspec.agent_slots,
                args = [],
              },
            ],
          }
        )
      in
      let inventory_json =
        std.serialize 'Json {
          schema = "kiln.fleet-inventory.v1",
          backend = "hc",
          executable = "/etc/kiln-fleet/bin/hc-wrapper.nu",
          session = cfg.herdr_session,
          environment = {
            home = cfg.state_dir,
            path = "/run/current-system/sw/bin",
          },
          machines = inventory_machines,
        }
      in
      let swarm_password_runtime_path =
        if is_socket_mode then
          "%{cfg.state_dir}/swarm/password"
        else
          cfg.swarm_password_path
      in
      let swarm_toml =
        m%"
          username = "kiln"
          from = %{nu_quote swarm_from}
          server = %{nu_quote cfg.swarm_server}
          relays = false
          password_file = %{nu_quote swarm_password_runtime_path}
        "%
        ++ (
          if cfg.swarm_server_endpoint_id != "" then
            "server_id = %{nu_quote cfg.swarm_server_endpoint_id}\n"
          else
            ""
        )
      in
      let cairn_roots_map =
        observed_repo_names
        |> std.array.map (fun rname =>
          {
            field = std.string.lowercase rname,
            value = (std.record.get rname cfg.observed_repositories).checkout,
          }
        )
        |> std.record.from_array
      in
      let capture_repos_map =
        dispatch_repo_names
        |> std.array.map (fun rname =>
          let slug = slug_for rname in
          {
            field = rname,
            value = {
              authority = "%{cfg.state_dir}/authorities/%{slug}.json",
              verification_profile = "%{cfg.state_dir}/verification-profiles/%{slug}.json",
            },
          }
        )
        |> std.record.from_array
      in
      let fleet_json =
        std.serialize 'Json {
          schema = "kiln.fleet.v1",
          machine = node_id,
          console_url = cfg.console_url,
          listen = ["%{cfg.http_bind_address}:%{std.to_string self_node.api_port}"],
          transport_policy = cfg.transport_policy,
          iroh_listen = true,
          iroh_bind_addr = "%{self_node.lan_ipv4}:%{std.to_string self_node.iroh_rpc_port}",
          iroh_secret_key_path = cfg.iroh_key_file,
          iroh_peers = iroh_peers_map,
          peers = cfg.tailscale_peers,
          operators = [node_id],
          authority_operator = cfg.agent_user,
          tailscale = "%{p.tailscale}/bin/tailscale",
          implementer = {
            database = "%{cfg.state_dir}/implementation.sqlite",
            enrollment = "/etc/kiln-fleet/enrollment.json",
          },
          inventory = "/etc/kiln-fleet/inventory.json",
          cairn_roots = cairn_roots_map,
          cairn_executable = "/etc/kiln-fleet/bin/cairn-wrapper.nu",
          swarm = {
            enabled = true,
            executable = "%{p."iroh-news"}/bin/iroh-news",
            state_dir = "%{cfg.state_dir}/swarm",
            config_file = "/etc/kiln-fleet/swarm.toml",
            group = "bots.claims",
            from = swarm_from,
            read_limit = 500,
            no_relays = true,
            environment = { HOME = cfg.state_dir },
          },
          decision_group = "bots.general",
          capture = {
            git = "/etc/kiln-fleet/bin/kiln-git.nu",
            tar = "%{p.gnutar}/bin/tar",
            export_root = "%{cfg.state_dir}/exports",
            verification_profiles = "%{cfg.state_dir}/verification-profiles",
            repositories = capture_repos_map,
            verify_argv = null,
            publish_argv = null,
          },
          dispatch = {
            enabled = true,
            kinds = ["omp"],
          },
          slurm = {
            enabled = true,
            cluster = cfg.slurm_cluster,
            default_partition = cfg.slurm_default_partition,
            allowed_partitions = cfg.slurm_allowed_partitions,
            sbatch = "/etc/kiln-fleet/bin/sbatch-wrapper.nu",
            squeue = "%{p.slurm}/bin/squeue",
            scancel = "/etc/kiln-fleet/bin/scancel-wrapper.nu",
            sacct = "%{p.slurm}/bin/sacct",
            sinfo = "%{p.slurm}/bin/sinfo",
            work_dir = cfg.slurm_work_dir,
            max_cpus = cfg.slurm_max_cpus,
            max_memory_mb = cfg.slurm_max_memory_mb,
            max_gpus = cfg.slurm_max_gpus,
            max_time_limit_minutes = cfg.slurm_max_time_limit_minutes,
            max_in_flight = cfg.slurm_max_in_flight,
          },
        }
      in
      let ci_triggers_json =
        std.serialize 'Json {
          schedulers = [
            {
              id = "kiln-main",
              rule = {
                kind = "single_branch",
                branch = "main",
              },
            },
          ],
          pollers = [
            {
              repository = "OnixResearch/kiln",
              remote = "https://github.com/OnixResearch/kiln.git",
              ref_name = "refs/heads/main",
              interval_ms = 60000,
              schedulers = ["kiln-main"],
            },
          ],
          work_targets = [
            {
              scheduler = "kiln-main",
              repository = "OnixResearch/kiln",
              priority = 100,
              budget_attempts = 3,
              permitted_paths = ["crates/kiln-fleet"],
            },
          ],
        }
      in

      let cairn_policy_files =
        observed_repo_names
        |> std.array.map (fun rname =>
          let spec = std.record.get rname cfg.observed_repositories in
          let slug = slug_for rname in
          {
            field = "kiln-fleet/policies/cairn-%{slug}.json",
            value = {
              text = std.serialize 'Json {
                repository = std.string.lowercase rname,
                project = spec.project,
                actor = "operator",
                requested_outcome = "Observe and track Cairn changes for %{rname}",
                acceptance = [
                  {
                    id = "cairn-verified",
                    statement = "Verified against exact candidate and repository gates",
                  },
                ],
                permitted_paths = [],
                permitted_effects = ["write_source"],
                verification_profile = "kiln-fleet-cairn-intake:%{rname}",
                budget = { attempts = 2, minutes_per_attempt = 60 },
                terminal_policy = "verified_pull_request",
                priority = 1,
              },
            },
          }
        )
        |> std.record.from_array
      in
      let github_policy_files =
        observed_repo_names
        |> std.array.flat_map (fun rname =>
          let spec = std.record.get rname cfg.observed_repositories in
          if spec.github_id == 0 then
            []
          else
            let slug = slug_for rname in
            let parts = std.string.split "/" rname in
            [
              {
                field = "kiln-fleet/policies/github-%{slug}.json",
                value = {
                  text = std.serialize 'Json {
                    repository = {
                      owner = std.array.at 0 parts,
                      repository = std.array.at 1 parts,
                      repository_id = spec.github_id,
                    },
                    project = spec.project,
                    requested_outcome = "Observe and track GitHub issues for %{rname}",
                    acceptance = [
                      {
                        id = "github-issue-verified",
                        statement = "Verified against exact candidate and repository gates",
                      },
                    ],
                    dependencies = [],
                    permitted_paths = [],
                    permitted_effects = ["write_source"],
                    verification_profile = "kiln-fleet-github-poll:%{rname}",
                    budget = { attempts = 2, minutes_per_attempt = 60 },
                    terminal_policy = "verified_pull_request",
                    priority = 1,
                  },
                },
              },
            ]
        )
        |> std.record.from_array
      in

      let allowed_ssh_targets_nu =
        agent_host_names
        |> std.array.map (fun h => nu_quote (std.record.get h cfg.agent_hosts).ssh_target)
        |> std.string.join ", "
      in
      let agent_hosts_nu =
        agent_host_names |> std.array.map nu_quote |> std.string.join ", "
      in
      let dispatch_repos_nu =
        dispatch_repo_names
        |> std.array.map (fun rname =>
          "{ name: %{nu_quote rname}, lower: %{nu_quote (std.string.lowercase rname)}, slug: %{nu_quote (slug_for rname)} }"
        )
        |> std.string.join ", "
      in
      let observed_repos_nu =
        observed_repo_names
        |> std.array.map (fun rname =>
          let spec = std.record.get rname cfg.observed_repositories in
          "{ name: %{nu_quote rname}, slug: %{nu_quote (slug_for rname)}, checkout: %{nu_quote spec.checkout}, cairn_policy: %{nu_quote spec.cairn_policy}, github_id: %{std.to_string spec.github_id} }"
        )
        |> std.string.join ", "
      in

      # Pure Nushell wrapper scripts (zero Bash/POSIX shell)
      let hc_as_agent_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          cd %{nu_quote cfg.agent_home}
          with-env {
            HOME: %{nu_quote cfg.agent_home},
            XDG_RUNTIME_DIR: %{nu_quote agent_runtime_dir},
            SSH_AUTH_SOCK: %{nu_quote "%{agent_runtime_dir}/yubikey-agent/yubikey-agent.sock"},
            SHELL: %{nu_quote cfg.login_shell},
            PATH: %{nu_quote "%{cfg.agent_home}/.local/bin:/etc/profiles/per-user/%{cfg.agent_user}/bin:/run/current-system/sw/bin"},
          } {
            exec %{p."herdr-core"}/bin/hc ...$args
          }
        }
      "% in
      let hc_wrapper_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          exec /run/wrappers/bin/sudo -n -u %{cfg.agent_user} %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/hc-as-agent.nu ...$args
        }
      "% in
      let pressure_probe_as_agent_nu = m%"
        #!%{p.nushell}/bin/nu
        def main [target: string] {
          let allowed = [%{allowed_ssh_targets_nu}]
          if not ($target in $allowed) {
            print -e $"kiln-fleet-pressure: target not allowlisted: ($target)"
            exit 64
          }
          let probe_cmd = "printf 'CPUS:%s\n' \"$(nproc 2>/dev/null || echo 0)\"; printf 'LOADAVG:%s\n' \"$(head -n 1 /proc/loadavg 2>/dev/null)\"; printf 'MEMINFO\n'; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo 2>/dev/null || true; printf 'GPU\n'; if command -v nvidia-smi >/dev/null 2>&1 && grep -qsx 0x10de /sys/bus/pci/devices/*/vendor; then nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null | grep -E '^[0-9]+,' || true; fi"
          with-env {
            HOME: %{nu_quote cfg.agent_home},
            XDG_RUNTIME_DIR: %{nu_quote agent_runtime_dir},
            SSH_AUTH_SOCK: %{nu_quote "%{agent_runtime_dir}/yubikey-agent/yubikey-agent.sock"},
          } {
            exec %{p.openssh}/bin/ssh -o BatchMode=yes -o ConnectTimeout=2 $target $probe_cmd
          }
        }
      "% in
      let pressure_probe_wrapper_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          exec /run/wrappers/bin/sudo -n -u %{cfg.agent_user} %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/pressure-probe-as-agent.nu ...$args
        }
      "% in
      let sbatch_as_agent_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          mkdir %{nu_quote cfg.slurm_work_dir}
          cd %{nu_quote cfg.slurm_work_dir}
          with-env {
            HOME: %{nu_quote cfg.agent_home},
            USER: %{nu_quote cfg.agent_user},
            LOGNAME: %{nu_quote cfg.agent_user},
            SHELL: %{nu_quote cfg.login_shell},
            PATH: %{nu_quote "%{cfg.agent_home}/.local/bin:/etc/profiles/per-user/%{cfg.agent_user}/bin:/run/current-system/sw/bin"},
            SLURM_CONF: %{nu_quote cfg.slurm_conf_path},
          } {
            exec %{p.slurm}/bin/sbatch ...$args
          }
        }
      "% in
      let sbatch_wrapper_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          exec /run/wrappers/bin/sudo -n -u %{cfg.agent_user} %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/sbatch-as-agent.nu ...$args
        }
      "% in
      let scancel_as_agent_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          with-env {
            HOME: %{nu_quote cfg.agent_home},
            USER: %{nu_quote cfg.agent_user},
            SLURM_CONF: %{nu_quote cfg.slurm_conf_path},
          } {
            exec %{p.slurm}/bin/scancel ...$args
          }
        }
      "% in
      let scancel_wrapper_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          exec /run/wrappers/bin/sudo -n -u %{cfg.agent_user} %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/scancel-as-agent.nu ...$args
        }
      "% in
      let cairn_ready_as_agent_nu = m%"
        #!%{p.nushell}/bin/nu
        def main [repo: string] {
          let observed = [%{observed_repos_nu}]
          let matched = ($observed | where {|r| $r.name == $repo })
          if ($matched | is-empty) {
            print -e $"kiln-fleet-cairn-ready: repository not allowlisted: ($repo)"
            exit 64
          }
          let spec = ($matched | first)
          let changes_dir = ($spec.checkout | path join ".cairn" "changes")
          if not ($changes_dir | path exists) {
            exit 3
          }
          let policy_args = if ($spec.cairn_policy | is-not-empty) {
            let ppath = ($spec.checkout | path join $spec.cairn_policy)
            if ($ppath | path exists) { ["--policy", $ppath] } else { [] }
          } else {
            []
          }
          exec %{p.kiln}/bin/cairn implementation-ready --root $spec.checkout ...$policy_args
        }
      "% in
      let cairn_as_agent_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          with-env {
            HOME: %{nu_quote cfg.agent_home},
            USER: %{nu_quote cfg.agent_user},
          } {
            exec %{p.kiln}/bin/cairn ...$args
          }
        }
      "% in
      let cairn_wrapper_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          exec /run/wrappers/bin/sudo -n -u %{cfg.agent_user} %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/cairn-as-agent.nu ...$args
        }
      "% in
      let kiln_git_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
          let key_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join "kiln-fleet-ssh-key") | path exists) {
            $cred_dir | path join "kiln-fleet-ssh-key"
          } else {
            %{nu_quote cfg.ssh_key_path}
          }
          let ssh_cmd = $"%{p.openssh}/bin/ssh -i ($key_path) -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=%{cfg.state_dir}/known_hosts"
          with-env { GIT_SSH_COMMAND: $ssh_cmd } {
            exec %{p.git}/bin/git ...$args
          }
        }
      "% in
      let prepare_nu = m%"
        #!%{p.nushell}/bin/nu
        let state_dir = %{nu_quote cfg.state_dir}
        let repos = [%{dispatch_repos_nu}]
        let git_bin = %{nu_quote "%{p.git}/bin/git"}
        let git_b3 = (^%{p.b3sum}/bin/b3sum --no-names $git_bin | str trim)

        mkdir ($state_dir | path join "exports")
        mkdir ($state_dir | path join "verification-profiles")
        mkdir ($state_dir | path join "authorities")
        mkdir ($state_dir | path join "repositories")
        mkdir ($state_dir | path join "swarm")
        mkdir %{nu_quote cfg.cluster_state_dir}

        for r in $repos {
          mkdir ($state_dir | path join "scratch" $r.slug)
          let bare = ($state_dir | path join "repositories" $"($r.slug).git")
          if not ($bare | path exists) {
            ^$git_bin init -q --bare $bare
          }
          let auth_file = ($state_dir | path join "authorities" $"($r.slug).json")
          ({
            repository: $r.lower,
            repository_root: $bare,
            scratch_root: ($state_dir | path join "scratch" $r.slug),
            git: { path: $git_bin, blake3: $git_b3 },
            worker_uid: %{std.to_string cfg.agent_uid},
          } | to json) | save -f $auth_file

          let profile_file = ($state_dir | path join "verification-profiles" $"($r.slug).json")
          let rendered = (^%{p."kiln-fleet"}/bin/kiln-fleet render-verification-profile --repository $r.lower)
          $rendered | save -f $profile_file
          let profile_id = (^%{p.b3sum}/bin/b3sum --no-names $profile_file | str trim)
          ^%{p.coreutils}/bin/ln -sfn $profile_file ($state_dir | path join "verification-profiles" $"($profile_id).json")
        }

        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        if ($cred_dir | is-not-empty) {
          let swarm_key = ($cred_dir | path join "swarm-secret-key")
          if ($swarm_key | path exists) {
            ^%{p.coreutils}/bin/ln -sfn $swarm_key ($state_dir | path join "swarm" "secret_key")
          }
          let swarm_pw = ($cred_dir | path join "swarm-password")
          if ($swarm_pw | path exists) {
            ^%{p.coreutils}/bin/ln -sfn $swarm_pw ($state_dir | path join "swarm" "password")
          }
        } else {
          if (%{nu_quote cfg.swarm_secret_key_path} | path exists) {
            ^%{p.coreutils}/bin/ln -sfn %{nu_quote cfg.swarm_secret_key_path} ($state_dir | path join "swarm" "secret_key")
          }
        }

        ^%{p.coreutils}/bin/ln -sfn /etc/kiln-fleet/ci-triggers.json ($state_dir | path join "ci-triggers.json")
        ^%{p."kiln-fleet"}/bin/kiln-fleet check-config --config /etc/kiln-fleet/fleet.json --skip-path-existence

        let target_ip = %{nu_quote "%{self_node.lan_ipv4}/"}
        mut lan_ready = false
        for _ in 1..30 {
          let addrs = (^%{p.iproute2}/bin/ip -4 addr show | complete)
          if ($addrs.exit_code == 0) and ($addrs.stdout | str contains $target_ip) {
            $lan_ready = true
            break
          }
          sleep 1sec
        }
        if not $lan_ready {
          print -e $"kiln-fleet-prepare: direct LAN address ($target_ip) did not come up within 30s"
          exit 1
        }
      "% in
      let cairn_intake_nu = m%"
        #!%{p.nushell}/bin/nu
        let observed = [%{observed_repos_nu}]
        let runtime_dir = ($env.RUNTIME_DIRECTORY? | default "/tmp")
        let seq_base = ((^%{p.coreutils}/bin/date +%s | str trim) | into int)
        mut idx = 0
        for r in $observed {
          $idx = $idx + 1
          let snap = ($runtime_dir | path join $"($r.slug).json")
          let res = (^/run/wrappers/bin/sudo -n -u %{cfg.agent_user} %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/cairn-ready-as-agent.nu $r.name | complete)
          if $res.exit_code == 0 {
            $res.stdout | save -f $snap
            let seq = ($seq_base * 100 + $idx)
            let intake = (^%{p."kiln-cairn-intake"}/bin/kiln-cairn-intake --database %{nu_quote "%{cfg.state_dir}/implementation.sqlite"} --enrollment /etc/kiln-fleet/enrollment.json --policy $"/etc/kiln-fleet/policies/cairn-($r.slug).json" --snapshot $snap --sequence ($seq | into string) | complete)
            if $intake.exit_code != 0 {
              print -e $"kiln-fleet-cairn-intake: intake skipped/failed for ($r.name)"
            }
          } else if $res.exit_code != 3 {
            let err_snippet = ($res.stderr | str substring 0..240)
            print -e $"kiln-fleet-cairn-intake: snapshot failed for ($r.name) [rc=($res.exit_code)]: ($err_snippet)"
          }
          rm -f $snap
        }
      "% in
      let github_poll_nu = m%"
        #!%{p.nushell}/bin/nu
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let token_file = if ($cred_dir | is-not-empty) and (($cred_dir | path join "github-token") | path exists) {
          $cred_dir | path join "github-token"
        } else {
          %{nu_quote cfg.github_token_path}
        }
        if not ($token_file | path exists) {
          print -e "kiln-fleet-github-poll: token credential missing; skipping"
          exit 0
        }
        let token_val = (open --raw $token_file | str trim)
        if ($token_val | is-empty) {
          print -e "kiln-fleet-github-poll: token credential empty; skipping"
          exit 0
        }
        let observed = ([%{observed_repos_nu}] | where {|r| $r.github_id > 0 })
        for r in $observed {
          let policy = $"/etc/kiln-fleet/policies/github-($r.slug).json"
          let poll = (^%{p.kiln}/bin/kiln-implementer poll --database %{nu_quote "%{cfg.state_dir}/implementation.sqlite"} --enrollment /etc/kiln-fleet/enrollment.json --policy $policy --secret-file $token_file --max-pages 10 --timeout-ms 30000 | complete)
          if $poll.exit_code != 0 {
            print -e $"kiln-fleet-github-poll: poll failed for ($r.name)"
          }
        }
      "% in
      let spec_sync_nu = m%"
        #!%{p.nushell}/bin/nu
        let api = %{nu_quote "http://%{cfg.http_bind_address}:%{std.to_string self_node.api_port}"}
        let repo = %{nu_quote "%{cfg.agent_home}/git/onix-core"}
        let hosts = [%{agent_hosts_nu}]

        for _ in 1..15 {
          let h = (^%{p.curl}/bin/curl -fsS --max-time 2 $"($api)/v1/health" | complete)
          if $h.exit_code == 0 {
            break
          }
          sleep 1sec
        }

        let origin_res = (^%{p.git}/bin/git -c $"safe.directory=($repo)" -C $repo rev-parse --verify refs/remotes/origin/main | complete)
        let head_res = (^%{p.git}/bin/git -c $"safe.directory=($repo)" -C $repo rev-parse --verify HEAD | complete)
        let host_meta = (try { open /run/current-system/onixos-host.json } catch { {} })
        let meta_rev = ($host_meta | get -o configuration_revision | default "" | str trim | str replace --regex "-dirty$" "")
        let target_rev = if $origin_res.exit_code == 0 and (($origin_res.stdout | str trim) | is-not-empty) {
          $origin_res.stdout | str trim
        } else if $head_res.exit_code == 0 and (($head_res.stdout | str trim) | is-not-empty) {
          $head_res.stdout | str trim
        } else {
          $meta_rev
        }
        if ($target_rev | is-empty) {
          print -e "kiln-fleet-spec-sync: unable to determine target_rev; skipping"
          exit 0
        }

        for host in $hosts {
          let target_ref = $"git+file://($repo)#($host)"
          mut synced = false
          for _attempt in 1..8 {
            let drift_res = (^%{p.curl}/bin/curl -fsS --max-time 5 $"($api)/v1/machines/drift" | complete)
            if $drift_res.exit_code != 0 {
              sleep 2sec
              continue
            }
            let drift = (try { $drift_res.stdout | from json } catch { {} })
            let spec = ($drift | get -o machines | default {} | get -o $host | default {} | get -o spec | default {})
            let cur_rev = ($spec | get -o target_rev | default "")
            let cur_ref = ($spec | get -o target_flake_ref | default "")
            let cur_gen = ($spec | get -o spec_generation | default 0 | into int)
            if ($cur_rev == $target_rev) and ($cur_ref == $target_ref) {
              $synced = true
              break
            }
            let payload = ({ target_rev: $target_rev, target_flake_ref: $target_ref, expected_generation: $cur_gen } | to json -r)
            let post_res = ($payload | ^%{p.curl}/bin/curl -fsS --max-time 5 -X POST $"($api)/v1/machines/($host)/spec" -H "content-type: application/json" --data-binary @- | complete)
            if $post_res.exit_code == 0 {
              $synced = true
              break
            }
            sleep 2sec
          }
          if not $synced {
            print -e $"kiln-fleet-spec-sync: failed to sync ($host) after 8 attempts"
            exit 1
          }
        }
      "% in
      let admit_nu = m%"
        #!%{p.nushell}/bin/nu
        def --wrapped main [...args: string] {
          let uid = ((^%{p.coreutils}/bin/id -u | str trim) | into int)
          if $uid != 0 {
            print -e "kiln-fleet-admit: run as root; it admits as %{cfg.service_user}"
            exit 2
          }
          exec %{p."util-linux-bin"}/bin/runuser -u %{cfg.service_user} -- %{p."kiln-cairn-intake"}/bin/kiln-cairn-intake --database %{nu_quote "%{cfg.state_dir}/implementation.sqlite"} --enrollment /etc/kiln-fleet/enrollment.json ...$args
        }
      "% in

      let cluster_cli_args =
        if cfg.cluster_enable then
          let peer_args =
            peer_voter_ids
            |> std.array.flat_map (fun pid =>
              let node = std.record.get pid cfg.cluster_nodes in
              ["--cluster-peer", "%{pid}=%{node.lan_ipv4}:%{std.to_string node.raft_port}"]
            )
          in
          let peer_api_args =
            peer_voter_ids
            |> std.array.flat_map (fun pid =>
              let node = std.record.get pid cfg.cluster_nodes in
              ["--cluster-peer-api", "%{pid}=iroh://%{node.endpoint_id}@%{node.lan_ipv4}:%{std.to_string node.iroh_rpc_port}"]
            )
          in
          let base =
            [
              "--unified",
              "--cluster-node-id",
              node_id,
              "--cluster-listen",
              "%{self_node.lan_ipv4}:%{std.to_string self_node.raft_port}",
            ]
            @ peer_args
            @ peer_api_args
            @ [
              "--cluster-key-file",
              "%d/cluster-key",
              "--cluster-state-dir",
              cfg.cluster_state_dir,
              "--cluster-tick-ms",
              std.to_string cfg.cluster_tick_ms,
              "--cluster-preferred-leader",
              cfg.preferred_leader,
            ]
            @ (if cfg.cluster_bootstrap then ["--cluster-bootstrap"] else [])
          in
          " " ++ (base |> std.array.map shell_arg |> std.string.join " ")
        else
          ""
      in

      let coordinator_creds =
        (
          if cfg.cluster_enable then
            [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "cluster-key" cfg.cluster_key_path).directive]
          else
            []
        )
        @ [
          (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "kiln-fleet-ssh-key" cfg.ssh_key_path).directive,
          (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "swarm-secret-key" cfg.swarm_secret_key_path).directive,
          (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "swarm-password" cfg.swarm_password_path).directive,
        ]
      in
      let coordinator_ordering =
        credentials.socket_unit_ordering
          cfg.credentials_mode
          ["network-online.target", "herdr-%{cfg.herdr_session}.service", "munged.service", "slurmctld.service"]
          ["network-online.target", "herdr-%{cfg.herdr_session}.service", "munged.service", "slurmctld.service"]
      in
      let github_poll_cred =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "github-token" cfg.github_token_path).directive
      in
      let github_poll_ordering =
        credentials.socket_unit_ordering
          cfg.credentials_mode
          ["network-online.target", "kiln-fleet.service"]
          ["network-online.target", "kiln-fleet.service"]
      in

      let wd = cfg.worker_daemon in
      let wd_token_arg =
        if is_socket_mode then "%d/github-shadow-token" else wd.shadow_token_path
      in
      let wd_args =
        [
          "worker-daemon",
          "--profile",
          wd.profile_path,
          "--identity",
          wd.identity,
          "--poll-ms",
          std.to_string wd.poll_ms,
        ]
        @ (if wd.max_jobs > 0 then ["--max-jobs", std.to_string wd.max_jobs] else [])
        @ (
          if wd.shadow_enable then
            [
              "--publish-shadow-repo",
              wd.shadow_repository,
              "--developer-profile",
              wd.developer_profile_path,
              "--developer-identity",
              wd.developer_identity,
              "--token-file",
              wd_token_arg,
            ]
            @ (if wd.shadow_only then ["--shadow-only"] else [])
            @ (if wd.watch_ref != "" then ["--watch-ref", wd.watch_ref] else [])
          else
            []
        )
      in
      let wd_cred_directives =
        if wd.shadow_enable then
          [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "github-shadow-token" wd.shadow_token_path).directive]
        else
          []
      in
      let wd_ordering =
        if wd.shadow_enable then
          credentials.socket_unit_ordering
            cfg.credentials_mode
            ["network-online.target", "kiln-web-service.service", "kiln-fleet.service"]
            ["network-online.target", "kiln-web-service.service", "kiln-fleet.service"]
        else
          {
            After = ["network-online.target", "kiln-web-service.service", "kiln-fleet.service"],
            Wants = ["network-online.target", "kiln-web-service.service", "kiln-fleet.service"],
          }
      in
      let worker_daemon_unit =
        if wd.enable then
          {
            "kiln-worker-daemon.service" = {
              sections = {
                Unit =
                  {
                    Description = "Kiln Web Service continuous self-CI worker daemon",
                    ConditionPathExists = wd.profile_path,
                    StartLimitIntervalSec = "0",
                  }
                  & wd_ordering,
                Service =
                  {
                    Type = "simple",
                    User = cfg.agent_user,
                    Group = cfg.agent_group,
                    Slice = cfg.agents_slice,
                    WorkingDirectory = wd.work_dir,
                    Environment = [
                      "HOME=%{cfg.agent_home}",
                      "PATH=%{p.coreutils}/bin:%{p.git}/bin:/run/current-system/sw/bin",
                    ],
                    ExecStart = "%{p."kiln-web-service"}/bin/kiln-web-service %{wd_args |> std.array.map shell_arg |> std.string.join " "}",
                    KillSignal = "SIGTERM",
                    KillMode = "control-group",
                    TimeoutStopSec = "%{std.to_string wd.graceful_shutdown_seconds}s",
                    Restart = "always",
                    RestartSec = "5s",
                    UMask = "0077",
                    NoNewPrivileges = "true",
                    PrivateTmp = "true",
                    ProtectSystem = "strict",
                    ProtectHome = "false",
                    ReadWritePaths = wd.extra_read_write_paths |> std.array.map (fun path => "-%{path}"),
                    ProtectKernelTunables = "true",
                    ProtectKernelModules = "true",
                    ProtectControlGroups = "true",
                    RestrictSUIDSGID = "true",
                    LockPersonality = "true",
                  }
                  & (if wd_cred_directives != [] then { LoadCredential = wd_cred_directives } else {}),
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let slurm_work_parent =
        let parts = std.string.split "/" cfg.slurm_work_dir in
        let parent_parts = std.array.slice 0 (std.array.length parts - 1) parts in
        let joined = std.string.join "/" parent_parts in
        if joined == "" then "/" else joined
      in
      let sudoers_rules = m%"
        # Managed by OnixOS (kiln-fleet-coordinator): narrow agent-account wrappers.
        %{cfg.service_user} ALL=(%{cfg.agent_user}) NOPASSWD: %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/hc-as-agent.nu *
        %{cfg.service_user} ALL=(%{cfg.agent_user}) NOPASSWD: %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/cairn-ready-as-agent.nu *
        %{cfg.service_user} ALL=(%{cfg.agent_user}) NOPASSWD: %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/cairn-as-agent.nu *
        %{cfg.service_user} ALL=(%{cfg.agent_user}) NOPASSWD: %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/pressure-probe-as-agent.nu *
        %{cfg.service_user} ALL=(%{cfg.agent_user}) NOPASSWD: %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/sbatch-as-agent.nu *
        %{cfg.service_user} ALL=(%{cfg.agent_user}) NOPASSWD: %{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/scancel-as-agent.nu *
      "% in

      let artifact_specs =
        (if cfg.cluster_enable then [{ path = cfg.cluster_key_path, secret = true }] else [])
        @ [
          { path = cfg.ssh_key_path, secret = true },
          { path = cfg.swarm_secret_key_path, secret = true },
          { path = cfg.swarm_password_path, secret = true },
          { path = cfg.github_token_path, secret = true },
        ]
        @ (if wd.enable && wd.shadow_enable then [{ path = wd.shadow_token_path, secret = true }] else [])
      in

      let udp_ports =
        if cfg.cluster_enable then
          [self_node.iroh_rpc_port, self_node.raft_port]
        else
          [self_node.iroh_rpc_port]
      in
      let lan_firewall_iface =
        std.record.from_array [
          {
            field = cfg.lan_interface,
            value = { allowed_udp_ports = udp_ports },
          },
        ]
      in

      {
        output =
          {
            host = {
              users = std.record.from_array [
                {
                  field = cfg.service_user,
                  value = {
                    group = cfg.service_user,
                    home = cfg.state_dir,
                    description = "Kiln fleet orchestration",
                  },
                },
              ],
              groups = std.record.from_array [
                { field = cfg.service_user, value = {} },
              ],
              packages = [
                p."kiln-fleet",
                p."kiln-branchfs-fuse",
                p."kiln-cairn-intake",
                p."kiln-web-service",
                p.herdr,
                p."herdr-core",
                p.acl,
                p.nushell,
              ],
              environment = {
                KILN_FLEET_SERVER = coordinator_iroh_url,
                KILN_FLEET_IROH_KEY_FILE = cfg.iroh_key_file,
              },
              tmpfiles = [
                "d %{cfg.state_dir} 0711 %{cfg.service_user} %{cfg.service_user} -",
                "d %{cfg.cluster_state_dir} 0700 %{cfg.service_user} %{cfg.service_user} -",
                "d %{cfg.agent_home}/.local/state/kiln-fleet 0700 %{cfg.agent_user} %{cfg.agent_group} -",
                "d %{cfg.agent_home}/.local/state/kiln-fleet/worktrees 0700 %{cfg.agent_user} %{cfg.agent_group} -",
                "a+ %{cfg.agent_home} - - - - u:%{cfg.service_user}:--x,m::--x",
                "a+ %{cfg.agent_home}/.local - - - - u:%{cfg.service_user}:--x",
                "a+ %{cfg.agent_home}/.local/state - - - - u:%{cfg.service_user}:--x",
                "a+ %{slurm_work_parent} - - - - u:%{cfg.service_user}:--x",
                "a+ %{cfg.slurm_work_dir} - - - - u:%{cfg.service_user}:r-x,d:u:%{cfg.service_user}:r-x",
              ],
              firewall = {
                interfaces = lan_firewall_iface,
              },
              files =
                {
                  "kiln-fleet/enrollment.json".text = enrollment_json,
                  "kiln-fleet/inventory.json".text = inventory_json,
                  "kiln-fleet/swarm.toml".text = swarm_toml,
                  "kiln-fleet/fleet.json".text = fleet_json,
                  "kiln-fleet/ci-triggers.json".text = ci_triggers_json,
                  "kiln-fleet/bin/hc-as-agent.nu" = { text = hc_as_agent_nu, mode = "0755" },
                  "kiln-fleet/bin/hc-wrapper.nu" = { text = hc_wrapper_nu, mode = "0755" },
                  "kiln-fleet/bin/pressure-probe-as-agent.nu" = { text = pressure_probe_as_agent_nu, mode = "0755" },
                  "kiln-fleet/bin/pressure-probe-wrapper.nu" = { text = pressure_probe_wrapper_nu, mode = "0755" },
                  "kiln-fleet/bin/sbatch-as-agent.nu" = { text = sbatch_as_agent_nu, mode = "0755" },
                  "kiln-fleet/bin/sbatch-wrapper.nu" = { text = sbatch_wrapper_nu, mode = "0755" },
                  "kiln-fleet/bin/scancel-as-agent.nu" = { text = scancel_as_agent_nu, mode = "0755" },
                  "kiln-fleet/bin/scancel-wrapper.nu" = { text = scancel_wrapper_nu, mode = "0755" },
                  "kiln-fleet/bin/cairn-ready-as-agent.nu" = { text = cairn_ready_as_agent_nu, mode = "0755" },
                  "kiln-fleet/bin/cairn-as-agent.nu" = { text = cairn_as_agent_nu, mode = "0755" },
                  "kiln-fleet/bin/cairn-wrapper.nu" = { text = cairn_wrapper_nu, mode = "0755" },
                  "kiln-fleet/bin/kiln-git.nu" = { text = kiln_git_nu, mode = "0755" },
                  "kiln-fleet/bin/prepare.nu" = { text = prepare_nu, mode = "0755" },
                  "kiln-fleet/bin/cairn-intake.nu" = { text = cairn_intake_nu, mode = "0755" },
                  "kiln-fleet/bin/github-poll.nu" = { text = github_poll_nu, mode = "0755" },
                  "kiln-fleet/bin/spec-sync.nu" = { text = spec_sync_nu, mode = "0755" },
                  "kiln-fleet/bin/admit.nu" = { text = admit_nu, mode = "0755" },
                  "sudoers.d/kiln-fleet-coordinator" = {
                    text = sudoers_rules,
                    mode = "0440",
                    user = "root",
                    group = "root",
                  },
                  "fish/conf.d/onixos-kiln-fleet-coordinator.fish".text = m%"
                    # Fish does not read /etc/profile; export Kiln Fleet coordinator endpoint.
                    set -gx KILN_FLEET_SERVER %{shell_arg coordinator_iroh_url}
                    set -gx KILN_FLEET_IROH_KEY_FILE %{shell_arg cfg.iroh_key_file}
                  "%,
                }
                & cairn_policy_files
                & github_policy_files,
              units =
                {
                  "herdr-%{cfg.herdr_session}.service" = {
                    sections = {
                      Unit = {
                        Description = "Headless herdr session for Kiln-dispatched agents (agents.slice)",
                        After = "network-online.target",
                        Wants = "network-online.target",
                      },
                      Service = {
                        User = cfg.agent_user,
                        Group = cfg.agent_group,
                        Slice = cfg.agents_slice,
                        X-RestartIfChanged = "false",
                        Environment = [
                          "HOME=%{cfg.agent_home}",
                          "SHELL=%{cfg.login_shell}",
                          "XDG_RUNTIME_DIR=%{agent_runtime_dir}",
                          "PATH=/etc/profiles/per-user/%{cfg.agent_user}/bin:/run/current-system/sw/bin",
                          "KILN_FLEET_SERVER=%{coordinator_iroh_url}",
                          "KILN_FLEET_IROH_KEY_FILE=%{cfg.iroh_key_file}",
                        ],
                        ExecStart = "%{p.herdr}/bin/herdr --session %{shell_arg cfg.herdr_session} server",
                        ExecStop = "%{p.herdr}/bin/herdr --session %{shell_arg cfg.herdr_session} server stop",
                        Restart = "on-failure",
                        RestartSec = "5",
                      },
                    },
                    wanted_by = ["multi-user.target"],
                  },
                  "kiln-fleet.service" = {
                    sections = {
                      Unit =
                        {
                          Description = "Kiln fleet orchestration: claim authority, 3-node Molten Raft HA, and herdr dispatcher",
                          StartLimitIntervalSec = "0",
                        }
                        & coordinator_ordering,
                      Service = {
                        User = cfg.service_user,
                        Group = cfg.service_user,
                        StateDirectory = cfg.service_user,
                        StateDirectoryMode = "0711",
                        UMask = "0077",
                        MemoryLow = cfg.memory_low,
                        CPUWeight = cfg.cpu_weight,
                        LoadCredential = coordinator_creds,
                        Environment = [
                          "KILN_FLEET_PRESSURE_HELPER=/etc/kiln-fleet/bin/pressure-probe-wrapper.nu",
                          "MALLOC_ARENA_MAX=1",
                          "MALLOC_MMAP_THRESHOLD_=65536",
                          "MALLOC_TRIM_THRESHOLD_=131072",
                          "SLURM_CONF=%{cfg.slurm_conf_path}",
                          "PATH=%{p.coreutils}/bin:%{p.iproute2}/bin:%{p.nushell}/bin:/run/current-system/sw/bin",
                        ],
                        ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/prepare.nu",
                        ExecStart = "%{p."kiln-fleet"}/bin/kiln-fleet run --config /etc/kiln-fleet/fleet.json%{cluster_cli_args}",
                        KillSignal = "SIGTERM",
                        TimeoutStopSec = "30s",
                        Restart = if cfg.cluster_enable then "always" else "on-failure",
                        RestartSec = "5",
                      },
                    },
                    wanted_by = ["multi-user.target"],
                  },
                  "kiln-fleet-cairn-intake.service" = {
                    sections = {
                      Unit = {
                        Description = "Kiln Fleet Cairn snapshot intake for enrolled repositories",
                        After = "kiln-fleet.service",
                        Wants = "kiln-fleet.service",
                      },
                      Service = {
                        Type = "oneshot",
                        User = cfg.service_user,
                        Group = cfg.service_user,
                        RuntimeDirectory = "kiln-fleet-cairn-intake",
                        RuntimeDirectoryMode = "0700",
                        UMask = "0077",
                        ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/cairn-intake.nu",
                      },
                    },
                  },
                  "kiln-fleet-cairn-intake.timer" = {
                    sections = {
                      Unit = {
                        Description = "Periodically admit Cairn snapshots into Kiln Fleet",
                      },
                      Timer = {
                        OnBootSec = "2min",
                        OnUnitActiveSec = "5min",
                        Persistent = "true",
                      },
                    },
                    wanted_by = ["timers.target"],
                  },
                  "kiln-fleet-github-poll.service" = {
                    sections = {
                      Unit =
                        {
                          Description = "Kiln Fleet GitHub issue polling for enrolled repositories",
                        }
                        & github_poll_ordering,
                      Service = {
                        Type = "oneshot",
                        User = cfg.service_user,
                        Group = cfg.service_user,
                        UMask = "0077",
                        LoadCredential = [github_poll_cred],
                        ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/github-poll.nu",
                      },
                    },
                  },
                  "kiln-fleet-github-poll.timer" = {
                    sections = {
                      Unit = {
                        Description = "Periodically poll GitHub issues into Kiln Fleet",
                      },
                      Timer = {
                        OnBootSec = "3min",
                        OnUnitActiveSec = "5min",
                        Persistent = "true",
                      },
                    },
                    wanted_by = ["timers.target"],
                  },
                  "kiln-fleet-spec-sync.service" = {
                    sections = {
                      Unit = {
                        Description = "Sync desired OnixOS MachineSpec revisions into Kiln Fleet",
                        After = "kiln-fleet.service",
                        Wants = "kiln-fleet.service",
                      },
                      Service = {
                        Type = "oneshot",
                        User = cfg.service_user,
                        Group = cfg.service_user,
                        ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-fleet/bin/spec-sync.nu",
                      },
                    },
                    wanted_by = ["multi-user.target"],
                  },
                  "kiln-fleet-spec-sync.timer" = {
                    sections = {
                      Unit = {
                        Description = "Periodically sync desired MachineSpec revisions into Kiln Fleet",
                      },
                      Timer = {
                        OnBootSec = "25s",
                        OnUnitActiveSec = "5min",
                        AccuracySec = "10s",
                      },
                    },
                    wanted_by = ["timers.target"],
                  },
                }
                & worker_daemon_unit,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        acl = "/nix/store/00000000000000000000000000000000-acl",
        b3sum = "/nix/store/00000000000000000000000000000000-b3sum",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        curl = "/nix/store/00000000000000000000000000000000-curl",
        git = "/nix/store/00000000000000000000000000000000-git",
        gnutar = "/nix/store/00000000000000000000000000000000-gnutar",
        herdr = "/nix/store/00000000000000000000000000000000-herdr",
        "herdr-core" = "/nix/store/00000000000000000000000000000000-herdr-core",
        iproute2 = "/nix/store/00000000000000000000000000000000-iproute2",
        "iroh-news" = "/nix/store/00000000000000000000000000000000-iroh-news",
        kiln = "/nix/store/00000000000000000000000000000000-kiln",
        "kiln-branchfs-fuse" = "/nix/store/00000000000000000000000000000000-kiln-branchfs-fuse",
        "kiln-cairn-intake" = "/nix/store/00000000000000000000000000000000-kiln-cairn-intake",
        "kiln-fleet" = "/nix/store/00000000000000000000000000000000-kiln-fleet",
        "kiln-web-service" = "/nix/store/00000000000000000000000000000000-kiln-web-service",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        openssh = "/nix/store/00000000000000000000000000000000-openssh",
        slurm = "/nix/store/00000000000000000000000000000000-slurm",
        tailscale = "/nix/store/00000000000000000000000000000000-tailscale",
        "util-linux-bin" = "/nix/store/00000000000000000000000000000000-util-linux-bin",
      }
      in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "kiln-fleet-coordinator",
              role_name = 'host,
              instance_name = "kiln-fleet-coordinator",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let sample = sample_out.host | onix.host.HostOutput in
      let fleet_svc = sample.units."kiln-fleet.service".sections.Service in
      let herdr_svc = sample.units."herdr-kiln.service".sections.Service in
      let wd_svc = sample.units."kiln-worker-daemon.service".sections.Service in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # JSON-serializable defaults & strict zero-Nix / zero-Clan-vars invariants
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sample_out,
        credentials.assert_zero_clan_vars sample_out,
        !(std.record.has_field "artifacts" sample_out),

        # Coordinator service: 3-node Molten Raft HA, loopback HTTP, direct LAN Iroh, control-plane cgroup
        fleet_svc.User == "kiln-fleet",
        fleet_svc.MemoryLow == "1G",
        fleet_svc.CPUWeight == 200,
        std.string.contains "--unified" fleet_svc.ExecStart,
        std.string.contains "--cluster-node-id britton-desktop" fleet_svc.ExecStart,
        std.string.contains "--cluster-listen 192.168.1.252:9420" fleet_svc.ExecStart,
        std.string.contains "--cluster-key-file %d/cluster-key" fleet_svc.ExecStart,
        std.string.contains "--cluster-bootstrap" fleet_svc.ExecStart,
        std.string.contains "nu --no-config-file /etc/kiln-fleet/bin/prepare.nu" fleet_svc.ExecStartPre,
        std.array.elem "cluster-key:/run/onix-creds/socket" fleet_svc.LoadCredential,
        std.array.elem "onix-creds-agent.socket" sample.units."kiln-fleet.service".sections.Unit.After,
        sample.firewall.interfaces.enp13s0.allowed_udp_ports == [9421, 9420],

        # Headless herdr-kiln in agents.slice
        herdr_svc.User == "brittonr",
        herdr_svc.Slice == "agents.slice",
        herdr_svc."X-RestartIfChanged" == "false",
        std.string.contains "--session kiln server" herdr_svc.ExecStart,

        # Continuous worker-daemon + GitHub kiln/ci-shadow publisher in agents.slice
        wd_svc.User == "brittonr",
        wd_svc.Slice == "agents.slice",
        std.string.contains "worker-daemon --profile /home/brittonr/.config/kiln/web-service/worker-v2.json" wd_svc.ExecStart,
        std.string.contains "--publish-shadow-repo OnixResearch/kiln" wd_svc.ExecStart,
        std.string.contains "--token-file %d/github-shadow-token" wd_svc.ExecStart,
        std.string.contains "--shadow-only --watch-ref refs/heads/main" wd_svc.ExecStart,
        std.array.elem "github-shadow-token:/run/onix-creds/socket" wd_svc.LoadCredential,

        # Timers & pure Nushell scripts (zero bash/nixos-version)
        sample.units."kiln-fleet-cairn-intake.timer".wanted_by == ["timers.target"],
        sample.units."kiln-fleet-github-poll.timer".wanted_by == ["timers.target"],
        sample.units."kiln-fleet-spec-sync.timer".wanted_by == ["timers.target"],
        std.string.contains "onixos-host.json" sample.files."kiln-fleet/bin/spec-sync.nu".text,
        !(std.string.contains "nixos-version" sample.files."kiln-fleet/bin/spec-sync.nu".text),
        sample.files."sudoers.d/kiln-fleet-coordinator".mode == "0440",

        # Negative contract tests
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_interface | force = "tailscale0" }) "britton-desktop")
          "forbids tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { cluster_bootstrap | force = true }) "aspen1")
          "cluster_bootstrap may only be true on preferred_leader",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { worker_daemon | force = plain_defaults.worker_daemon & { shadow_enable | force = false, shadow_only | force = true } }) "britton-desktop")
          "shadow_only requires shadow_enable",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
