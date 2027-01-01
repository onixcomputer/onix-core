# Native Zero-Nix OnixOS `systemd-host` P2P Mantle Builder Pool Daemon.
#
# Runs `kiln pool daemon` directly on native OnixOS hosts (`aspen1`, `aspen2`,
# etc.) with `--executor=mantle` and `--mantle-bin=.../bin/mantle`, bounded
# systemd cgroup lending caps (`CPUQuota` / `MemoryMax`), Ed25519 Iroh QUIC
# identity reuse (`/var/lib/kiln-mantle/cas/iroh-secret.key`), and direct LAN
# UDP firewall opening — with ZERO Nix packages, ZERO `nix.settings`, and ZERO
# `nix-daemon`.
#
# Also links `kiln`, `mantle`, and `bwrap` into `/run/current-system/sw/bin` so
# operators and swarm workers have `kiln pool status` and `mantle` on PATH.
fun onix =>
  let compute_budget = import "../lib/compute-budget.ncl" in
  let service_name = "p2p-builder-pool" in
  let percent_per_cpu = 100 in
  let restart_delay = "5s" in

  let is_safe_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r\\t '\"]+$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[ \\t\\r\\n'\"].*" v)
  in
  let is_unix_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_valid_port = fun v =>
    std.is_number v && v % 1 == 0 && v >= 1 && v <= 65535
  in
  let is_lend_cpus = fun v =>
    std.is_number v && v % 1 == 0 && v >= 1 && v <= 256
  in
  let is_memory_limit = fun v =>
    std.is_string v && std.string.is_match "^[1-9][0-9]*[KMGT]$" v
  in
  let valid_admission_modes = ["quorum", "trusted-fleet", "replay-verified"] in
  let valid_executors = ["auto", "mantle", "nix"] in

  let SafeAbsolutePath = std.contract.from_predicate is_safe_absolute_path in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let LendCpus = std.contract.from_predicate is_lend_cpus in
  let MemoryLimit = std.contract.from_predicate is_memory_limit in
  let AdmissionMode =
    std.contract.from_predicate (fun v =>
      std.is_string v && std.array.elem v valid_admission_modes
    )
  in
  let ExecutorMode =
    std.contract.from_predicate (fun v =>
      std.is_string v && std.array.elem v valid_executors
    )
  in

  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let shell_args = fun words => words |> std.array.map shell_arg |> std.string.join " " in

  let _validate_settings_impl = fun cfg =>
    if !(is_safe_absolute_path cfg.socket_path) then
      'Error { message = "%{service_name}: socket_path must be a clean non-root absolute path without '..'" }
    else if !(is_unix_name cfg.group) then
      'Error { message = "%{service_name}: group must be a valid Unix group name" }
    else if !(std.is_string cfg.admission_mode && std.array.elem cfg.admission_mode valid_admission_modes) then
      'Error { message = "%{service_name}: admission_mode must be one of quorum, trusted-fleet, replay-verified" }
    else if !(std.is_number cfg.quorum_min_builders && cfg.quorum_min_builders % 1 == 0 && cfg.quorum_min_builders >= 1) then
      'Error { message = "%{service_name}: quorum_min_builders must be a positive integer" }
    else if cfg.admission_mode == "quorum" && cfg.quorum_min_builders < 2 then
      'Error { message = "%{service_name}: admission_mode='quorum' requires quorum_min_builders >= 2 (fail-closed zero-trust boundary)" }
    else if cfg.admission_mode == "trusted-fleet" && std.array.length cfg.trusted_builder_keys == 0 then
      'Error { message = "%{service_name}: admission_mode='trusted-fleet' requires at least one explicit trusted_builder_keys entry" }
    else if !(std.array.all is_safe_token cfg.trusted_builder_keys) then
      'Error { message = "%{service_name}: trusted_builder_keys entries must be non-empty whitespace-free tokens" }
    else if !(is_valid_port cfg.listen_port) then
      'Error { message = "%{service_name}: listen_port must be in 1..=65535" }
    else if !(is_valid_port cfg.peer_port) then
      'Error { message = "%{service_name}: peer_port must be in 1..=65535" }
    else if !(is_safe_absolute_path cfg.iroh_secret_key) then
      'Error { message = "%{service_name}: iroh_secret_key must be a clean non-root absolute path without '..'" }
    else if !(is_safe_absolute_path cfg.peers_file) then
      'Error { message = "%{service_name}: peers_file must be a clean non-root absolute path without '..'" }
    else if !(std.is_string cfg.executor && std.array.elem cfg.executor valid_executors) then
      'Error { message = "%{service_name}: executor must be one of auto, mantle, nix" }
    else if !(is_safe_token cfg.firewall_interface) then
      'Error { message = "%{service_name}: firewall_interface must be a non-empty interface name" }
    else if cfg.firewall_interface == "tailscale0" then
      'Error { message = "%{service_name}: firewall_interface forbids tailscale0 (direct LAN underlay only)" }
    else if cfg.lend_enable && !(is_lend_cpus cfg.lend_cpus) then
      'Error { message = "%{service_name}: lend_cpus must be in 1..=256 when lending is enabled" }
    else if cfg.lend_enable && !(is_memory_limit cfg.lend_memory) then
      'Error { message = "%{service_name}: lend_memory must match <N>[KMGT] when lending is enabled" }
    else if cfg.lend_enable && !(is_lend_cpus cfg.lend_jobs && cfg.lend_jobs <= cfg.lend_cpus) then
      'Error { message = "%{service_name}: lend_jobs must be in 1..=lend_cpus when lending is enabled" }
    else if std.record.has_field "builder_id" cfg && !(is_safe_token cfg.builder_id) then
      'Error { message = "%{service_name}: builder_id must be a non-empty whitespace-free token when set" }
    else if std.record.has_field "jobserver_fifo_path" cfg && !(compute_budget.is_valid_jobserver_fifo cfg.jobserver_fifo_path) then
      'Error { message = "%{service_name}: jobserver_fifo_path must be a clean absolute path under /run/<dir>/<name> without '..', whitespace, or /run/secrets" }
    else if std.record.has_field "chunk_affinity_enabled" cfg && !(std.is_bool cfg.chunk_affinity_enabled) then
      'Error { message = "%{service_name}: chunk_affinity_enabled must be a Bool" }
    else if std.record.has_field "global_scheduler_max_jobs" cfg && !(std.is_number cfg.global_scheduler_max_jobs && std.number.is_integer cfg.global_scheduler_max_jobs && cfg.global_scheduler_max_jobs >= 1) then
      'Error { message = "%{service_name}: global_scheduler_max_jobs must be a positive integer (>= 1)" }
    else if std.record.has_field "manage_jobserver_dir" cfg && !(std.is_bool cfg.manage_jobserver_dir) then
      'Error { message = "%{service_name}: manage_jobserver_dir must be a Bool" }
    else if std.record.has_field "jobserver_group" cfg && !(is_unix_name cfg.jobserver_group) then
      'Error { message = "%{service_name}: jobserver_group must be a valid Unix group name" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/p2p-builder-pool-host",
        description = "Zero-Nix native OnixOS P2P Mantle builder pool daemon over relay-first Iroh QUIC.",
        categories = ["build", "networking", "mantle"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Native zero-Nix OnixOS systemd-host P2P Mantle builder pool daemon, PATH packages, and LAN UDP firewall rule (zero Nix packages, nix.settings, or nix-daemon).",
          },
        ],
      },
      packages = [
        "bubblewrap",
        "coreutils",
        "kiln",
        "mantle-bin",
      ],
      roles.host =
        {
          socket_path
            | doc "Unix domain socket exposed by kiln pool daemon for local status and hook clients."
            | SafeAbsolutePath
            | default
            = "/run/p2p-builder-pool/socket",
          group
            | doc "System group permitted to query local builder-pool status and link codes."
            | onix.UnixName
            | default
            = "wheel",
          admission_mode
            | doc "Zero-trust store admission policy for remote P2P builder outputs (quorum | trusted-fleet | replay-verified)."
            | AdmissionMode
            | default
            = "quorum",
          quorum_min_builders
            | doc "Minimum distinct-owner builders required for bit-for-bit quorum admission (>= 2 when admission_mode is quorum)."
            | onix.PositiveInteger
            | default
            = 2,
          trusted_builder_keys
            | doc "Explicitly allowlisted Ed25519 builder EndpointIds when admission_mode is trusted-fleet."
            | Array SafeToken
            | default
            = [],
          listen_port
            | doc "UDP port bound by kiln pool daemon for Iroh QUIC transport (1..=65535)."
            | onix.Port
            | default
            = 7782,
          peer_port
            | doc "UDP port dialed when connecting to peers loaded from peers_file (1..=65535)."
            | onix.Port
            | default
            = 7782,
          iroh_secret_key
            | doc "Read-only Ed25519 Iroh secret key file matching /etc/kiln/mantle-cas-peers.json."
            | SafeAbsolutePath
            | default
            = "/var/lib/kiln-mantle/cas/iroh-secret.key",
          peers_file
            | doc "Declarative fleet peers JSON manifest passed via --peers-file."
            | SafeAbsolutePath
            | default
            = "/etc/kiln/mantle-cas-peers.json",
          executor
            | doc "Build executor backend used by kiln pool daemon (mantle default for zero-Nix OnixOS hosts)."
            | ExecutorMode
            | default
            = "mantle",
          firewall_interface
            | doc "Direct LAN interface opening UDP listen_port for Iroh QUIC builder pool traffic."
            | SafeToken
            | default
            = "enp191s0",
          open_firewall
            | doc "Open listen_port/UDP on firewall_interface."
            | Bool
            | default
            = true,
          lend_enable
            | doc "Whether this host lends bounded cgroup-capped CPU/memory slots to the P2P builder pool."
            | Bool
            | default
            = true,
          lend_cpus
            | doc "Maximum physical CPUs lent to the pool (enforced via systemd CPUQuota = lend_cpus * 100%, 1..=256)."
            | LendCpus
            | default
            = 4,
          lend_memory
            | doc "Maximum memory lent to the pool (enforced via systemd MemoryMax, e.g. 8G)."
            | MemoryLimit
            | default
            = "8G",
          lend_jobs
            | doc "Maximum concurrent pool builds hosted on this machine (must not exceed lend_cpus)."
            | LendCpus
            | default
            = 2,
          builder_id
            | doc "Optional explicit builder identity passed via --builder-id."
            | SafeToken
            | optional,
          relay
            | doc "Optional private Iroh relay URL passed via --relay."
            | onix.Url
            | optional,
          jobserver_fifo_path
            | doc "Shared POSIX FIFO jobserver path for unified host-wide Mantle/P2P build scheduling (under /run/)."
            | compute_budget.JobserverFifoPath
            | default
            = compute_budget.default_jobserver_fifo,
          chunk_affinity_enabled
            | doc "Enable cache-coherent chunk affinity across host build scheduling planes."
            | Bool
            | default
            = true,
          global_scheduler_max_jobs
            | doc "Host-wide GlobalBuildScheduler concurrency cap exported via MANTLE_GLOBAL_SCHEDULER_MAX_JOBS."
            | onix.PositiveInteger
            | default
            = compute_budget.aspen3_default_budget.mantle_max_jobs,
          manage_jobserver_dir
            | doc "Whether this service emits the canonical systemd-tmpfiles rule for the shared jobserver runtime directory (enable on at most ONE unit per host to prevent tmpfiles collisions)."
            | Bool
            | default
            = false,
          jobserver_group
            | doc "Canonical Unix group owning the shared jobserver runtime directory when manage_jobserver_dir is true."
            | onix.UnixName
            | default
            = compute_budget.default_jobserver_group,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let kiln_bin = "%{p.kiln}/bin/kiln" in
      let mantle_bin = "%{p."mantle-bin"}/bin/mantle" in
      let bwrap_bin = "%{p.bubblewrap}/bin/bwrap" in
      let relay_flags =
        if std.record.has_field "relay" cfg then
          ["--relay=%{cfg.relay}"]
        else
          []
      in
      let builder_id_flags =
        if std.record.has_field "builder_id" cfg then
          ["--builder-id=%{cfg.builder_id}"]
        else
          []
      in
      let key_flags =
        cfg.trusted_builder_keys
        |> std.array.map (fun k => "--trusted-builder-key=%{k}")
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
        [
          kiln_bin,
          "pool",
          "daemon",
          "--socket=%{cfg.socket_path}",
          "--group=%{cfg.group}",
          "--admission-mode=%{cfg.admission_mode}",
          "--quorum-min-builders=%{std.to_string cfg.quorum_min_builders}",
          "--listen-port=%{std.to_string cfg.listen_port}",
          "--peer-port=%{std.to_string cfg.peer_port}",
          "--iroh-secret-key=%{cfg.iroh_secret_key}",
          "--peers-file=%{cfg.peers_file}",
          "--executor=%{cfg.executor}",
          "--mantle-bin=%{mantle_bin}",
        ]
        @ builder_id_flags
        @ relay_flags
        @ key_flags
        @ lend_flags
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
      let jobserver_rw_path = compute_budget.jobserver_read_write_path eff_jobserver_fifo in
      let scheduler_env_list =
        compute_budget.plane_scheduler_env_vars {
          global_scheduler_max_jobs = eff_global_max_jobs,
          jobserver_fifo_path = eff_jobserver_fifo,
          chunk_affinity_enabled = eff_chunk_affinity,
        }
        |> compute_budget.env_record_to_systemd_list
      in
      {
        output.host = {
          packages = [p.kiln, p."mantle-bin", p.bubblewrap],
          tmpfiles =
            if eff_manage_jobserver_dir then
              [compute_budget.jobserver_tmpfiles_rule_with_group eff_jobserver_fifo eff_jobserver_group]
            else
              [],
          units."%{service_name}.service" = {
            sections = {
              Unit = {
                Description = "Zero-Trust P2P Mantle Builder Pool Daemon",
                After = ["network-online.target", "mantle-cas-http.service"],
                Wants = ["network-online.target"],
              },
              Service =
                {
                  Type = "simple",
                  ExecStart = shell_args daemon_args,
                  Environment =
                    [
                      "PATH=%{p."mantle-bin"}/bin:%{p.bubblewrap}/bin:%{p.coreutils}/bin:/run/current-system/sw/bin",
                      "SNIX_BUILD_BWRAP=%{bwrap_bin}",
                    ]
                    @ scheduler_env_list,
                  StateDirectory = service_name,
                  StateDirectoryMode = "0700",
                  RuntimeDirectory = service_name,
                  RuntimeDirectoryMode = "0750",
                  ReadWritePaths = [jobserver_rw_path],
                  Group = cfg.group,
                  Restart = "always",
                  RestartSec = restart_delay,
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                }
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
            wanted_by = ["multi-user.target"],
          },
          firewall.interfaces."%{cfg.firewall_interface}" = {
            allowed_udp_ports = if cfg.open_firewall then [cfg.listen_port] else [],
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        bubblewrap = "/nix/store/00000000000000000000000000000000-bubblewrap",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        kiln = "/nix/store/00000000000000000000000000000000-kiln",
        "mantle-bin" = "/nix/store/00000000000000000000000000000000-mantle-bin",
      }
      in
      let run = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "p2p-builder-pool-host",
              role_name = 'host,
              instance_name = "p2p-builder-pool",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let aspen1 = run "aspen1" { builder_id = "aspen1" } in
      let aspen2 = run "aspen2" { builder_id = "aspen2" } in
      let no_lend = run "aspen2" { lend_enable | force = false } in
      let trusted_fleet =
        run
          "aspen2"
          {
            admission_mode | force = "trusted-fleet",
            trusted_builder_keys | force = ["666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17"],
            open_firewall | force = false,
          }
      in
      let custom_sched =
        run
          "aspen3"
          {
            builder_id = "aspen3",
            jobserver_fifo_path | force = "/run/onix-sched/aspen3.fifo",
            chunk_affinity_enabled | force = false,
            global_scheduler_max_jobs | force = 12,
            manage_jobserver_dir | force = true,
          }
      in
      let svc1 = aspen1.units."p2p-builder-pool.service" in
      let svc2 = aspen2.units."p2p-builder-pool.service" in
      let custom_svc = custom_sched.units."p2p-builder-pool.service" in
      let plain_cfg = {
        socket_path = "/run/p2p-builder-pool/socket",
        group = "wheel",
        admission_mode = "quorum",
        quorum_min_builders = 2,
        trusted_builder_keys = [],
        listen_port = 7782,
        peer_port = 7782,
        iroh_secret_key = "/var/lib/kiln-mantle/cas/iroh-secret.key",
        peers_file = "/etc/kiln/mantle-cas-peers.json",
        executor = "mantle",
        firewall_interface = "enp191s0",
        open_firewall = true,
        lend_enable = true,
        lend_cpus = 4,
        lend_memory = "8G",
        lend_jobs = 2,
      }
      in
      [
        # Positive: JSON-serializable defaults and zero Nix packages
        std.is_string (std.serialize 'Json plain_cfg),
        interface.packages == ["bubblewrap", "coreutils", "kiln", "mantle-bin"],
        !(std.array.elem "nix" interface.packages),
        !(std.array.elem "onix-core-nix" interface.packages),
        aspen1.packages
        == [
          mock_packages.kiln,
          mock_packages."mantle-bin",
          mock_packages.bubblewrap,
        ],

        # Positive: systemd unit ExecStart, Environment, ordering, and cgroup caps
        svc1.wanted_by == ["multi-user.target"],
        svc1.sections.Unit.After == ["network-online.target", "mantle-cas-http.service"],
        svc1.sections.Service.ExecStart
        == "/nix/store/00000000000000000000000000000000-kiln/bin/kiln pool daemon --socket=/run/p2p-builder-pool/socket --group=wheel --admission-mode=quorum --quorum-min-builders=2 --listen-port=7782 --peer-port=7782 --iroh-secret-key=/var/lib/kiln-mantle/cas/iroh-secret.key --peers-file=/etc/kiln/mantle-cas-peers.json --executor=mantle --mantle-bin=/nix/store/00000000000000000000000000000000-mantle-bin/bin/mantle --builder-id=aspen1 --lend --cpus=4 --memory=8G --jobs=2",
        std.string.contains "--builder-id=aspen2" svc2.sections.Service.ExecStart,
        svc1.sections.Service.Environment
        == [
          "PATH=/nix/store/00000000000000000000000000000000-mantle-bin/bin:/nix/store/00000000000000000000000000000000-bubblewrap/bin:/nix/store/00000000000000000000000000000000-coreutils/bin:/run/current-system/sw/bin",
          "SNIX_BUILD_BWRAP=/nix/store/00000000000000000000000000000000-bubblewrap/bin/bwrap",
          "MANTLE_CHUNK_AFFINITY_ENABLED=1",
          "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/mantle-scheduler/jobserver.fifo",
          "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=8",
        ],
        svc1.sections.Service.ReadWritePaths == ["-/run/mantle-scheduler"],
        aspen1.tmpfiles == [],
        custom_sched.tmpfiles == ["d /run/onix-sched 0775 root wheel -"],
        custom_svc.sections.Service.ReadWritePaths == ["-/run/onix-sched"],
        std.array.elem "MANTLE_CHUNK_AFFINITY_ENABLED=0" custom_svc.sections.Service.Environment,
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/onix-sched/aspen3.fifo" custom_svc.sections.Service.Environment,
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=12" custom_svc.sections.Service.Environment,
        svc1.sections.Service.StateDirectory == "p2p-builder-pool",
        svc1.sections.Service.RuntimeDirectory == "p2p-builder-pool",
        svc1.sections.Service.RuntimeDirectoryMode == "0750",
        svc1.sections.Service.Group == "wheel",
        svc1.sections.Service.CPUQuota == "400%",
        svc1.sections.Service.MemoryMax == "8G",
        !(std.record.has_field "CPUQuota" no_lend.units."p2p-builder-pool.service".sections.Service),
        !(std.record.has_field "MemoryMax" no_lend.units."p2p-builder-pool.service".sections.Service),
        !(std.string.contains "--lend" no_lend.units."p2p-builder-pool.service".sections.Service.ExecStart),

        # Positive: LAN UDP firewall rule
        aspen1.firewall.interfaces.enp191s0.allowed_udp_ports == [7782],
        trusted_fleet.firewall.interfaces.enp191s0.allowed_udp_ports == [],
        std.string.contains "--admission-mode=trusted-fleet" trusted_fleet.units."p2p-builder-pool.service".sections.Service.ExecStart,
        std.string.contains "--trusted-builder-key=666610da54a2a0872d81ba91dc213a8b1a2e62b3ef4deb924dfbb8d3fce73d17" trusted_fleet.units."p2p-builder-pool.service".sections.Service.ExecStart,

        # Negative: fail-closed validation contracts
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { admission_mode | force = "quorum", quorum_min_builders | force = 1 }))
          "quorum_min_builders >= 2",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { admission_mode | force = "trusted-fleet", trusted_builder_keys | force = [] }))
          "at least one explicit trusted_builder_keys",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lend_cpus | force = 2, lend_jobs | force = 4 }))
          "lend_jobs must be in 1..=lend_cpus",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_port | force = 0 }))
          "listen_port must be in 1..=65535",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peer_port | force = 70000 }))
          "peer_port must be in 1..=65535",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_secret_key | force = "/var/lib/../etc/key" }))
          "iroh_secret_key must be a clean non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peers_file | force = "relative/peers.json" }))
          "peers_file must be a clean non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { executor | force = "invalid" }))
          "executor must be one of auto, mantle, nix",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { firewall_interface | force = "tailscale0" }))
          "forbids tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { jobserver_fifo_path = "/tmp/jobserver.fifo" }))
          "under /run/<dir>/<name>",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { jobserver_fifo_path = "/run/mantle-scheduler/../escape.fifo" }))
          "under /run/<dir>/<name>",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { global_scheduler_max_jobs = 0 }))
          "positive integer",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
