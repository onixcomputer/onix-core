# Zero-Trust P2P Nix/Mantle Builder Pool: peer role.
#
# Native OnixOS port of onix-core's Clan p2p-builder-pool service
# (modules/p2p-builder-pool): dynamic Nix build-hook, mandatory
# builders-use-substitutes = true, systemd cgroup lending caps
# (CPUQuota / MemoryMax), zero-trust store admission
# ('quorum | 'trusted_fleet | 'replay_verified), and fail-closed assertions.
#
# The sidecar p2p-builder-pool.nix adds onix-core-mantle-p2p-hook
# (inputs.mantle.packages.<system>.mantle-p2p-hook) and onix-core-nix to
# mkFlake's package set. Optional daemon_binary and peers_file allow flipping
# seamlessly from mantle-p2p-hook daemon mode to live Iroh `kiln pool daemon`
# mode via inventory without schema churn.
fun onix =>
  let nixlib = import "../lib/nixos.ncl" in
  let compute_budget = import "../lib/compute-budget.ncl" in
  let service_name = "p2p-builder-pool" in
  let percent_per_cpu = 100 in
  let restart_delay = "5s" in

  let LendCpus =
    std.contract.from_predicate (fun n =>
      std.is_number n && n % 1 == 0 && n >= 1 && n <= 256
    )
  in
  let MemoryLimit =
    std.contract.from_predicate (fun s =>
      std.is_string s && std.string.is_match "^[1-9][0-9]*[KMGT]$" s
    )
  in
  let AbsoluteSafePath =
    std.contract.from_predicate (fun s =>
      std.is_string s
      && std.string.is_match "^/[^ \\t\\r\\n'\"]+$" s
      && !(std.string.contains ".." s)
    )
  in
  let SafeToken =
    std.contract.from_predicate (fun s =>
      std.is_string s
      && std.string.length s > 0
      && !(std.string.is_match ".*[ \\t\\r\\n'\"].*" s)
    )
  in
  let admission_mode_cli = fun mode =>
    mode
    |> match {
      'quorum => "quorum",
      'trusted_fleet => "trusted-fleet",
      'replay_verified => "replay-verified",
    }
  in
  let prefer_cli = fun pref =>
    pref
    |> match {
      'here => "here",
      'pool => "pool",
    }
  in
  let executor_cli = fun exec =>
    exec
    |> match {
      'auto => "auto",
      'mantle => "mantle",
      'nix => "nix",
    }
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let shell_args = fun words => words |> std.array.map shell_arg |> std.string.join " " in
  let is_kiln_binary = fun path =>
    std.string.is_match ".*/kiln$" path || path == "kiln"
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/p2p-builder-pool",
        description = "Zero-Trust P2P Nix/Mantle remote builder pool over relay-first Iroh QUIC.",
        categories = ["nix", "build", "networking"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "nixos",
            targets = ["nixos"],
            rationale = "Dynamic Nix build-hook, nix.conf settings, and cgroup-capped systemd daemon are NixOS services",
          },
        ],
      },
      packages = [
        "onix-core-mantle-p2p-hook",
        "onix-core-nix",
      ],
      roles.peer = {
        prefer
          | doc "Placement preference when both local slots and the P2P builder pool are free."
          | std.enum.TagOrString
          | [| 'here, 'pool |]
          | priority -5
          = 'here,
        relay
          | doc "Private Iroh relay URL for relay-first NAT rendezvous (unset uses configured default)."
          | onix.Url
          | optional,
        admission_mode
          | doc "Zero-trust store admission policy for remote P2P builder outputs (never open ambient root)."
          | std.enum.TagOrString
          | [| 'quorum, 'trusted_fleet, 'replay_verified |]
          | priority -5
          = 'quorum,
        quorum_min_builders
          | doc "Minimum distinct-owner builders required for bit-for-bit quorum admission (>= 2 when admission_mode is 'quorum)."
          | onix.PositiveInteger
          | priority -5
          = 2,
        trusted_builder_keys
          | doc "Explicitly allowlisted Ed25519 builder EndpointIds when admission_mode is 'trusted_fleet."
          | Array SafeToken
          | priority -5
          = [],
        lend_enable
          | doc "Whether this host lends bounded cgroup-capped CPU/memory slots to the P2P builder pool."
          | Bool
          | priority -5
          = false,
        lend_cpus
          | doc "Maximum physical CPUs lent to the pool (enforced via systemd CPUQuota = lend_cpus * 100%, 1..=256)."
          | LendCpus
          | priority -5
          = 4,
        lend_memory
          | doc "Maximum memory lent to the pool (enforced via systemd MemoryMax, e.g. 8G)."
          | MemoryLimit
          | priority -5
          = "8G",
        lend_jobs
          | doc "Maximum concurrent pool builds hosted on this machine (must not exceed lend_cpus)."
          | LendCpus
          | priority -5
          = 1,
        group
          | doc "System group permitted to query local builder-pool status and link codes."
          | onix.UnixName
          | priority -5
          = "wheel",
        socket_path
          | doc "Unix domain socket shared between the Nix build-hook shim and persistent pool daemon."
          | AbsoluteSafePath
          | priority -5
          = "/run/p2p-builder-pool/socket",
        hook_binary
          | doc "Optional absolute path overriding the resolved mantle-p2p-hook binary."
          | AbsoluteSafePath
          | optional,
        daemon_binary
          | doc "Optional absolute path for the persistent pool daemon (unset uses resolved mantle-p2p-hook; set to kiln binary path for live Iroh kiln pool daemon mode)."
          | AbsoluteSafePath
          | optional,
        peers_file
          | doc "Optional absolute path to a declarative fleet peers JSON manifest (e.g. /etc/kiln/mantle-cas-peers.json) passed via --peers-file."
          | AbsoluteSafePath
          | optional,
        listen_port
          | doc "Optional UDP port bound by kiln pool daemon for Iroh QUIC transport (1..=65535)."
          | onix.Port
          | optional,
        peer_port
          | doc "Optional UDP port dialed when connecting to declarative peers from peers_file (1..=65535)."
          | onix.Port
          | optional,
        iroh_secret_key
          | doc "Optional clean absolute path to read-only Ed25519 Iroh secret key file."
          | AbsoluteSafePath
          | optional,
        executor
          | doc "Optional build executor backend for kiln pool daemon ('auto | 'mantle | 'nix)."
          | std.enum.TagOrString
          | [| 'auto, 'mantle, 'nix |]
          | optional,
        open_firewall
          | doc "Optional flag to open listen_port/UDP (default 7782) in networking.firewall.allowedUDPPorts."
          | Bool
          | optional,
        jobserver_fifo_path
          | doc "Shared POSIX FIFO jobserver path for unified host-wide Mantle/P2P build scheduling (under /run/)."
          | compute_budget.JobserverFifoPath
          | priority -5
          = compute_budget.default_jobserver_fifo,
        chunk_affinity_enabled
          | doc "Enable cache-coherent chunk affinity across host build scheduling planes."
          | Bool
          | priority -5
          = true,
        global_scheduler_max_jobs
          | doc "Host-wide GlobalBuildScheduler concurrency cap exported via MANTLE_GLOBAL_SCHEDULER_MAX_JOBS."
          | onix.PositiveInteger
          | priority -5
          = compute_budget.aspen3_default_budget.mantle_max_jobs,
        manage_jobserver_dir
          | doc "Whether this service emits the canonical systemd-tmpfiles rule for the shared jobserver runtime directory (enable on at most ONE unit per host to prevent tmpfiles collisions)."
          | Bool
          | priority -5
          = false,
        jobserver_group
          | doc "Canonical Unix group owning the shared jobserver runtime directory when manage_jobserver_dir is true."
          | onix.UnixName
          | priority -5
          = compute_budget.default_jobserver_group,
      },
    },

    impl = fun args =>
      let cfg = args.settings in
      let resolved_hook_bin = "%{args.package_paths.onix-core-mantle-p2p-hook}/bin/mantle-p2p-hook" in
      let hook_bin =
        if std.record.has_field "hook_binary" cfg then
          cfg.hook_binary
        else
          resolved_hook_bin
      in
      let daemon_bin =
        if std.record.has_field "daemon_binary" cfg then
          cfg.daemon_binary
        else
          hook_bin
      in
      let is_kiln = is_kiln_binary daemon_bin in
      let mode_str = admission_mode_cli cfg.admission_mode in
      let prefer_str = prefer_cli cfg.prefer in
      let key_flags =
        cfg.trusted_builder_keys
        |> std.array.map (fun k => "--trusted-builder-key=%{k}")
      in
      let hook_args =
        [
          hook_bin,
          "--socket=%{cfg.socket_path}",
          "hook",
          "--prefer=%{prefer_str}",
          "--admission-mode=%{mode_str}",
          "--quorum-min-builders=%{std.to_string cfg.quorum_min_builders}",
        ]
        @ key_flags
      in
      let daemon_prefix =
        if is_kiln then
          [daemon_bin, "pool", "daemon", "--socket=%{cfg.socket_path}"]
        else
          [daemon_bin, "--socket=%{cfg.socket_path}", "daemon"]
      in
      let relay_flags =
        if std.record.has_field "relay" cfg then
          ["--relay=%{cfg.relay}"]
        else
          []
      in
      let peers_flags =
        if std.record.has_field "peers_file" cfg then
          ["--peers-file=%{cfg.peers_file}"]
        else
          []
      in
      let has_listen_port = std.record.has_field "listen_port" cfg in
      let has_peer_port = std.record.has_field "peer_port" cfg in
      let has_iroh_secret_key = std.record.has_field "iroh_secret_key" cfg in
      let has_executor = std.record.has_field "executor" cfg in
      let kiln_flags =
        if is_kiln then
          (if has_listen_port then ["--listen-port=%{std.to_string cfg.listen_port}"] else [])
          @ (if has_peer_port then ["--peer-port=%{std.to_string cfg.peer_port}"] else [])
          @ (if has_iroh_secret_key then ["--iroh-secret-key=%{cfg.iroh_secret_key}"] else [])
          @ (if has_executor then ["--executor=%{executor_cli cfg.executor}"] else [])
        else
          []
      in
      let lend_flags =
        if cfg.lend_enable then
          [
            "--lend",
            "--cpus=%{std.to_string cfg.lend_cpus}",
            "--memory=%{cfg.lend_memory}",
            "--jobs=%{std.to_string cfg.lend_jobs}",
          ]
        else
          []
      in
      let daemon_args =
        daemon_prefix
        @ [
          "--group=%{cfg.group}",
          "--admission-mode=%{mode_str}",
          "--quorum-min-builders=%{std.to_string cfg.quorum_min_builders}",
        ]
        @ relay_flags
        @ peers_flags
        @ kiln_flags
        @ key_flags
        @ lend_flags
      in
      let has_peers_file = std.record.has_field "peers_file" cfg in
      let open_firewall = std.record.has_field "open_firewall" cfg && cfg.open_firewall in
      let firewall_port = if has_listen_port then cfg.listen_port else 7782 in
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
      let jobserver_fifo_valid = compute_budget.is_valid_jobserver_fifo eff_jobserver_fifo in
      let global_jobs_valid =
        std.is_number eff_global_max_jobs
        && eff_global_max_jobs % 1 == 0
        && eff_global_max_jobs >= 1
      in
      let jobserver_rw_path =
        if jobserver_fifo_valid then
          compute_budget.jobserver_read_write_path eff_jobserver_fifo
        else
          "-%{compute_budget.default_jobserver_dir}"
      in
      let scheduler_env =
        if jobserver_fifo_valid && global_jobs_valid then
          compute_budget.plane_scheduler_env_vars {
            global_scheduler_max_jobs = eff_global_max_jobs,
            jobserver_fifo_path = eff_jobserver_fifo,
            chunk_affinity_enabled = eff_chunk_affinity,
          }
        else
          {}
      in
      let scheduler_env_list = compute_budget.env_record_to_systemd_list scheduler_env in
      {
        output.nixos =
          {
            assertions = [
              {
                assertion = std.string.is_match "^/.*" hook_bin,
                message = "%{service_name}: hook_binary must resolve to an absolute path",
              },
              {
                assertion = std.string.is_match "^/.*" daemon_bin,
                message = "%{service_name}: daemon_binary must resolve to an absolute path",
              },
              {
                assertion = !has_peers_file || (std.string.is_match "^/.*" cfg.peers_file && !(std.string.contains ".." cfg.peers_file)),
                message = "%{service_name}: peers_file must be a clean absolute path without '..' when set",
              },
              {
                assertion = hook_args |> std.array.all (fun arg => !(std.string.is_match ".*[ \\t\\r\\n'\"].*" arg)),
                message = "%{service_name}: build-hook arguments must not contain whitespace or quotes",
              },
              {
                assertion = cfg.admission_mode != 'quorum || cfg.quorum_min_builders >= 2,
                message = "%{service_name}: admission_mode='quorum requires quorum_min_builders >= 2 (fail-closed zero-trust boundary)",
              },
              {
                assertion = cfg.admission_mode != 'trusted_fleet || std.array.length cfg.trusted_builder_keys > 0,
                message = "%{service_name}: admission_mode='trusted_fleet requires at least one explicit trusted_builder_keys entry",
              },
              {
                assertion = !cfg.lend_enable || (cfg.lend_cpus >= 1 && cfg.lend_cpus <= 256),
                message = "%{service_name}: lend_cpus must be in 1..=256 when lending is enabled",
              },
              {
                assertion = !cfg.lend_enable || (cfg.lend_jobs >= 1 && cfg.lend_jobs <= cfg.lend_cpus),
                message = "%{service_name}: lend_jobs must be in 1..=lend_cpus when lending is enabled",
              },
              {
                assertion = !has_listen_port || (cfg.listen_port >= 1 && cfg.listen_port <= 65535),
                message = "%{service_name}: listen_port must be in 1..=65535 when set",
              },
              {
                assertion = !has_peer_port || (cfg.peer_port >= 1 && cfg.peer_port <= 65535),
                message = "%{service_name}: peer_port must be in 1..=65535 when set",
              },
              {
                assertion = !has_iroh_secret_key || (std.string.is_match "^/.*" cfg.iroh_secret_key && !(std.string.contains ".." cfg.iroh_secret_key)),
                message = "%{service_name}: iroh_secret_key must be a clean absolute path without '..' when set",
              },
              {
                assertion = jobserver_fifo_valid,
                message = "%{service_name}: jobserver_fifo_path must be a clean absolute path under /run/<dir>/<name> without '..', whitespace, or /run/secrets",
              },
              {
                assertion = global_jobs_valid,
                message = "%{service_name}: global_scheduler_max_jobs must be a positive integer (>= 1)",
              },
            ],

            environment.systemPackages = [args.packages.onix-core-mantle-p2p-hook],

            # Dynamic Nix build-hook + mandatory remote substitute fetching
            # (cuts closure upload volume from hundreds of MB to <1 MB).
            # Nix parses `build-hook` as whitespace-delimited tokens (not a shell
            # command), so join verified whitespace-free args without shell quotes.
            nix.settings = {
              build-hook = std.string.join " " hook_args,
              builders-use-substitutes = nixlib.mk_default true,
            },

            systemd.tmpfiles.rules =
              if eff_manage_jobserver_dir then
                [
                  compute_budget.jobserver_nixos_tmpfiles_rule
                    (if jobserver_fifo_valid then eff_jobserver_fifo else compute_budget.default_jobserver_fifo)
                    eff_jobserver_group,
                ]
              else
                [],

            systemd.services."%{service_name}" = {
              description = "Zero-Trust P2P Nix/Mantle Builder Pool Daemon",
              wantedBy = ["multi-user.target"],
              wants = ["network-online.target"],
              after = ["network-online.target", "mantle-cas-http.service"],
              path = [args.packages.onix-core-nix, args.packages.onix-core-mantle-p2p-hook],

              serviceConfig =
                {
                  ExecStart = shell_args daemon_args,
                  StateDirectory = service_name,
                  StateDirectoryMode = "0700",
                  RuntimeDirectory = service_name,
                  RuntimeDirectoryMode = "0750",
                  ReadWritePaths = [jobserver_rw_path],
                  Environment = scheduler_env_list,
                  Group = cfg.group,
                  Restart = "always",
                  RestartSec = restart_delay,
                  NoNewPrivileges = true,
                  PrivateTmp = true,
                }
                # Zero-container cgroup lending caps: builds run inside this service,
                # so systemd CPUQuota and MemoryMax enforce host protection natively.
                & (
                  if cfg.lend_enable then
                    {
                      CPUQuota = "%{std.to_string (cfg.lend_cpus * percent_per_cpu)}%",
                      MemoryMax = cfg.lend_memory,
                    }
                  else
                    {}
                ),
            },
          }
          & (
            if open_firewall then
              {
                networking.firewall.allowedUDPPorts = [firewall_port],
              }
            else
              {}
          ),
      },

    tests | not_exported =
      let defaults = interface.roles.peer in
      let test_packages = {
        onix-core-mantle-p2p-hook = "/nix/store/00000000000000000000000000000000-mantle-p2p-hook",
        onix-core-nix = "/nix/store/00000000000000000000000000000000-nix",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "p2p-builder-pool",
              role_name = 'peer,
              settings = defaults & overrides,
              instance_name = "p2p-builder-pool",
              machine_name = "aspen2",
              packages = test_packages,
            }
          )
        ).output.nixos
      in
      let aspen2 = run { lend_enable = true, lend_cpus = 4, lend_memory = "8G", lend_jobs = 2 } in
      let desktop = run { lend_enable = true, lend_cpus = 8, lend_memory = "8G", lend_jobs = 2, prefer = 'pool } in
      let kiln_mode =
        run {
          lend_enable = true,
          lend_cpus = 4,
          lend_memory = "8G",
          lend_jobs = 2,
          daemon_binary = "/run/current-system/sw/bin/kiln",
          peers_file = "/etc/kiln/mantle-cas-peers.json",
          relay = "https://relay.onix.internal",
          listen_port = 7782,
          peer_port = 7782,
          iroh_secret_key = "/var/lib/kiln-mantle/cas/iroh-secret.key",
          executor = 'auto,
          open_firewall = true,
        }
      in
      let trusted_ok =
        run {
          admission_mode = 'trusted_fleet,
          trusted_builder_keys = ["666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17"],
        }
      in
      let bad_quorum = run { admission_mode = 'quorum, quorum_min_builders = 1 } in
      let bad_trusted = run { admission_mode = 'trusted_fleet, trusted_builder_keys = [] } in
      let bad_jobs = run { lend_enable = true, lend_cpus = 2, lend_jobs = 4 } in
      let custom_sched =
        run {
          lend_enable = true,
          lend_cpus = 6,
          lend_memory = "8G",
          lend_jobs = 2,
          jobserver_fifo_path = "/run/onix-sched/custom.fifo",
          chunk_affinity_enabled = false,
          global_scheduler_max_jobs = 12,
          manage_jobserver_dir = true,
        }
      in
      let svc = aspen2.systemd.services.p2p-builder-pool in
      let kiln_svc = kiln_mode.systemd.services.p2p-builder-pool in
      let custom_svc = custom_sched.systemd.services.p2p-builder-pool in
      [
        defaults.prefer == 'here,
        defaults.admission_mode == 'quorum,
        defaults.quorum_min_builders == 2,
        !defaults.lend_enable,
        defaults.lend_cpus == 4,
        defaults.lend_memory == "8G",
        defaults.lend_jobs == 1,
        defaults.group == "wheel",
        defaults.socket_path == "/run/p2p-builder-pool/socket",
        defaults.jobserver_fifo_path == "/run/mantle-scheduler/jobserver.fifo",
        defaults.chunk_affinity_enabled == true,
        defaults.global_scheduler_max_jobs == 8,
        defaults.manage_jobserver_dir == false,
        defaults.jobserver_group == "wheel",
        std.array.all (fun a => a.assertion) aspen2.assertions,
        std.array.all (fun a => a.assertion) desktop.assertions,
        std.array.all (fun a => a.assertion) kiln_mode.assertions,
        std.array.all (fun a => a.assertion) trusted_ok.assertions,
        std.array.all (fun a => a.assertion) custom_sched.assertions,
        aspen2.nix.settings.build-hook == "/nix/store/00000000000000000000000000000000-mantle-p2p-hook/bin/mantle-p2p-hook --socket=/run/p2p-builder-pool/socket hook --prefer=here --admission-mode=quorum --quorum-min-builders=2",
        aspen2.nix.settings.builders-use-substitutes.content == true,
        aspen2.nix.settings.builders-use-substitutes.priority == 1000,
        aspen2.environment.systemPackages == [test_packages.onix-core-mantle-p2p-hook],
        aspen2.systemd.tmpfiles.rules == [],
        svc.path == [test_packages.onix-core-nix, test_packages.onix-core-mantle-p2p-hook],
        svc.serviceConfig.ReadWritePaths == ["-/run/mantle-scheduler"],
        svc.serviceConfig.Environment
        == [
          "MANTLE_CHUNK_AFFINITY_ENABLED=1",
          "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/mantle-scheduler/jobserver.fifo",
          "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=8",
        ],
        svc.serviceConfig.CPUQuota == "400%",
        svc.serviceConfig.MemoryMax == "8G",
        svc.serviceConfig.ExecStart == "/nix/store/00000000000000000000000000000000-mantle-p2p-hook/bin/mantle-p2p-hook --socket=/run/p2p-builder-pool/socket daemon --group=wheel --admission-mode=quorum --quorum-min-builders=2 --lend --cpus=4 --memory=8G --jobs=2",
        desktop.systemd.services.p2p-builder-pool.serviceConfig.CPUQuota == "800%",
        desktop.systemd.services.p2p-builder-pool.serviceConfig.MemoryMax == "8G",
        std.string.contains "--prefer=pool" desktop.nix.settings.build-hook,
        !(std.record.has_field "CPUQuota" (run {}).systemd.services.p2p-builder-pool.serviceConfig),
        !(std.record.has_field "MemoryMax" (run {}).systemd.services.p2p-builder-pool.serviceConfig),
        # Unified scheduler override propagation (opt-in tmpfiles ownership + '-' ReadWritePaths)
        custom_sched.systemd.tmpfiles.rules == ["d /run/onix-sched 2775 root wheel - -"],
        custom_svc.serviceConfig.ReadWritePaths == ["-/run/onix-sched"],
        custom_svc.serviceConfig.Environment
        == [
          "MANTLE_CHUNK_AFFINITY_ENABLED=0",
          "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/onix-sched/custom.fifo",
          "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=12",
        ],
        # Live Iroh kiln pool daemon + peers-file + QUIC ports/key/executor/firewall parity.
        kiln_svc.serviceConfig.ExecStart == "/run/current-system/sw/bin/kiln pool daemon --socket=/run/p2p-builder-pool/socket --group=wheel --admission-mode=quorum --quorum-min-builders=2 --relay=https://relay.onix.internal --peers-file=/etc/kiln/mantle-cas-peers.json --listen-port=7782 --peer-port=7782 --iroh-secret-key=/var/lib/kiln-mantle/cas/iroh-secret.key --executor=auto --lend --cpus=4 --memory=8G --jobs=2",
        kiln_mode.networking.firewall.allowedUDPPorts == [7782],
        !(std.record.has_field "networking" aspen2),
        svc.after == ["network-online.target", "mantle-cas-http.service"],
        std.string.contains "--admission-mode=trusted-fleet" trusted_ok.nix.settings.build-hook,
        # Fail-closed zero-trust boundary negative tests.
        !(std.array.at 4 bad_quorum.assertions).assertion,
        !(std.array.at 5 bad_trusted.assertions).assertion,
        !(std.array.at 7 bad_jobs.assertions).assertion,
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
