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
        if is_kiln_binary daemon_bin then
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
        @ key_flags
        @ lend_flags
      in
      let has_peers_file = std.record.has_field "peers_file" cfg in
      {
        output.nixos = {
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

          systemd.services."%{service_name}" = {
            description = "Zero-Trust P2P Nix/Mantle Builder Pool Daemon",
            wantedBy = ["multi-user.target"],
            wants = ["network-online.target"],
            after = ["network-online.target"],
            path = [args.packages.onix-core-nix, args.packages.onix-core-mantle-p2p-hook],

            serviceConfig =
              {
                ExecStart = shell_args daemon_args,
                StateDirectory = service_name,
                StateDirectoryMode = "0700",
                RuntimeDirectory = service_name,
                RuntimeDirectoryMode = "0750",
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
        },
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
      let svc = aspen2.systemd.services.p2p-builder-pool in
      let kiln_svc = kiln_mode.systemd.services.p2p-builder-pool in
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
        std.array.all (fun a => a.assertion) aspen2.assertions,
        std.array.all (fun a => a.assertion) desktop.assertions,
        std.array.all (fun a => a.assertion) kiln_mode.assertions,
        std.array.all (fun a => a.assertion) trusted_ok.assertions,
        aspen2.nix.settings.build-hook == "/nix/store/00000000000000000000000000000000-mantle-p2p-hook/bin/mantle-p2p-hook --socket=/run/p2p-builder-pool/socket hook --prefer=here --admission-mode=quorum --quorum-min-builders=2",
        aspen2.nix.settings.builders-use-substitutes.content == true,
        aspen2.nix.settings.builders-use-substitutes.priority == 1000,
        aspen2.environment.systemPackages == [test_packages.onix-core-mantle-p2p-hook],
        svc.path == [test_packages.onix-core-nix, test_packages.onix-core-mantle-p2p-hook],
        svc.serviceConfig.CPUQuota == "400%",
        svc.serviceConfig.MemoryMax == "8G",
        svc.serviceConfig.ExecStart == "/nix/store/00000000000000000000000000000000-mantle-p2p-hook/bin/mantle-p2p-hook --socket=/run/p2p-builder-pool/socket daemon --group=wheel --admission-mode=quorum --quorum-min-builders=2 --lend --cpus=4 --memory=8G --jobs=2",
        desktop.systemd.services.p2p-builder-pool.serviceConfig.CPUQuota == "800%",
        desktop.systemd.services.p2p-builder-pool.serviceConfig.MemoryMax == "8G",
        std.string.contains "--prefer=pool" desktop.nix.settings.build-hook,
        !(std.record.has_field "CPUQuota" (run {}).systemd.services.p2p-builder-pool.serviceConfig),
        !(std.record.has_field "MemoryMax" (run {}).systemd.services.p2p-builder-pool.serviceConfig),
        # Live Iroh kiln pool daemon + peers-file flip without schema churn.
        kiln_svc.serviceConfig.ExecStart == "/run/current-system/sw/bin/kiln pool daemon --socket=/run/p2p-builder-pool/socket --group=wheel --admission-mode=quorum --quorum-min-builders=2 --relay=https://relay.onix.internal --peers-file=/etc/kiln/mantle-cas-peers.json --lend --cpus=4 --memory=8G --jobs=2",
        std.string.contains "--admission-mode=trusted-fleet" trusted_ok.nix.settings.build-hook,
        # Fail-closed zero-trust boundary negative tests.
        !(std.array.at 4 bad_quorum.assertions).assertion,
        !(std.array.at 5 bad_trusted.assertions).assertion,
        !(std.array.at 7 bad_jobs.assertions).assertion,
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
