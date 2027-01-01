# Strictly ZERO-NIX Native OnixOS Mantle incremental daemon (`mantle-daemon.service`)
# and opt-in zero-install `$PATH` FUSE mount (`mantle-omnibin.service`).
#
# Runs `mantle --state-dir <daemon_state_dir> serve daemon --socket <socket_path>`
# (persistent incremental DICE + `.rmeta` pipelining daemon) backed by the unified
# host Mantle CA-store (`/var/lib/kiln-mantle/state`), direct-LAN cross-arch remote
# builders (`/etc/kiln/mantle-remote-builders.json`), and shared
# `mantle-action-result-v1` trust policy (`/etc/kiln/mantle-action-result-trust.json`),
# probing `mantle serve daemon --help` and falling back cleanly to
# `mantle eval-daemon serve` on pre-upgrade `mantle-bin` packages.
#
# `mantle-omnibin.service` (`mantle mount omnibin`) is strictly opt-in
# (`enable_omnibin | default = false`) so no FUSE mount is added unless requested.
#
# Zero `nix`/`nix-store` packages, zero Clan vars, pure Nickel + Nushell, eagerly
# contract-validated via `std.seq _validated`.
fun onix =>
  let compute_budget = import "../lib/compute-budget.ncl" in
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let is_safe_absolute_path = fun v =>
    std.is_string v
    && std.string.length v > 1
    && std.string.is_match "^/[^\\s\\n\\r]+$" v
    && !(std.string.is_match "/$" v)
    && !(credentials.has_path_traversal v)
  in
  let is_valid_state_dir = fun v =>
    is_safe_absolute_path v
    && !(credentials.is_forbidden_secret_path v)
    && !(std.string.is_match "^/nix/store(/|$)" v)
    && !(std.string.is_match "^/tmp(/|$)" v)
    && !(std.string.is_match "^/var/tmp(/|$)" v)
    && !(std.string.is_match "^/run(/|$)" v)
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
  let is_valid_port_str = fun port_str =>
    if !(std.is_string port_str) || !(std.string.is_match "^[1-9][0-9]{0,4}$" port_str) then
      false
    else
      let port_num = std.string.to_number port_str in
      port_num >= 1 && port_num <= 65535
  in
  let is_valid_eval_listen_addr = fun v =>
    if !(std.is_string v) || std.string.length v < 3 || std.string.is_match "[\\s\\n\\r]" v then
      false
    else if std.string.is_match "^[0-9.]+:[1-9][0-9]{0,4}$" v then
      let parts = std.string.split ":" v in
      let ip = std.array.at 0 parts in
      let port_str = std.array.at 1 parts in
      std.array.length parts == 2
      && is_valid_ipv4 ip
      && ip != "0.0.0.0"
      && (ip == "127.0.0.1" || fleet.is_direct_lan_ipv4 ip)
      && is_valid_port_str port_str
    else
      false
  in
  let is_forbidden_nix_name = fun pkg =>
    pkg == "nix"
    || pkg == "nix-store"
    || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg
  in
  let is_valid_pkg_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[A-Za-z0-9._+-]+$" v
    && !(is_forbidden_nix_name v)
  in
  let is_int_in = fun lo hi v =>
    std.is_number v && std.number.is_integer v && v >= lo && v <= hi
  in
  let SafeAbsolutePath =
    std.contract.from_predicate is_safe_absolute_path
  in
  let StateDirPath =
    std.contract.custom (fun label value =>
      if is_valid_state_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state dir '%{std.to_string value}': must be a persistent non-root absolute path outside /nix/store, /run, /tmp, /var/tmp, and /run/secrets"
        |> std.contract.blame
    )
  in
  let EvalListenAddr =
    std.contract.custom (fun label value =>
      if is_valid_eval_listen_addr value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid eval_listen_addr '%{std.to_string value}': expected 127.0.0.1:<port> or RFC1918 LAN IPv4:<port> (0.0.0.0, port 0, and Tailscale CGNAT 100.64.0.0/10 are forbidden)"
        |> std.contract.blame
    )
  in
  let OmnibinPkg =
    std.contract.from_predicate is_valid_pkg_name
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
    let has_store_prefix = std.record.has_field "store_prefix" cfg in
    let bad_omnibin_pkgs =
      cfg.omnibin_packages
      |> std.array.filter (fun pkg => !(is_valid_pkg_name pkg))
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "mantle-daemon rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_valid_state_dir cfg.daemon_state_dir) then
      'Error { message = "mantle-daemon daemon_state_dir must be a persistent non-root absolute path outside /nix/store, /run, /tmp, and /var/tmp" }
    else if !(is_valid_state_dir cfg.mantle_state_dir) then
      'Error { message = "mantle-daemon mantle_state_dir must be a persistent non-root absolute path outside /nix/store, /run, /tmp, and /var/tmp" }
    else if has_store_prefix && cfg.store_prefix != "/mantle/store" then
      'Error { message = "mantle-daemon store_prefix must equal '/mantle/store'" }
    else if !(is_safe_absolute_path cfg.socket_path) then
      'Error { message = "mantle-daemon socket_path must be a safe non-root absolute path without '..'" }
    else if !(is_valid_eval_listen_addr cfg.eval_listen_addr) then
      'Error { message = "mantle-daemon eval_listen_addr '%{std.to_string cfg.eval_listen_addr}' must be 127.0.0.1:<port> or RFC1918 LAN IPv4:<port> (0.0.0.0 and CGNAT 100.64.0.0/10 are forbidden)" }
    else if !(is_int_in 1 1024 cfg.max_sessions) then
      'Error { message = "mantle-daemon max_sessions must be an integer in 1..=1024" }
    else if !(is_int_in 1 128 cfg.max_concurrency) then
      'Error { message = "mantle-daemon max_concurrency must be an integer in 1..=128" }
    else if !(is_safe_absolute_path cfg.cas_peers_file) then
      'Error { message = "mantle-daemon cas_peers_file must be a safe non-root absolute path without '..'" }
    else if !(is_safe_absolute_path cfg.remote_builders_file) then
      'Error { message = "mantle-daemon remote_builders_file must be a safe non-root absolute path without '..'" }
    else if !(is_safe_absolute_path cfg.action_result_trust_file) then
      'Error { message = "mantle-daemon action_result_trust_file must be a safe non-root absolute path without '..'" }
    else if !(is_safe_absolute_path cfg.omnibin_mount_dir) || std.string.is_match "^/nix/store(/|$)" cfg.omnibin_mount_dir then
      'Error { message = "mantle-daemon omnibin_mount_dir must be a safe non-root absolute path outside /nix/store" }
    else if std.array.length cfg.omnibin_packages == 0 || std.array.length bad_omnibin_pkgs > 0 then
      'Error { message = "mantle-daemon omnibin_packages must be a non-empty list of zero-Nix package names" }
    else if fleet.has_duplicates cfg.omnibin_packages then
      'Error { message = "mantle-daemon omnibin_packages must not contain duplicates" }
    else if std.record.has_field "jobserver_fifo_path" cfg && !(compute_budget.is_valid_jobserver_fifo cfg.jobserver_fifo_path) then
      'Error { message = "mantle-daemon jobserver_fifo_path must be a clean absolute path under /run/<dir>/<name> without '..', whitespace, or /run/secrets" }
    else if std.record.has_field "jobserver_group" cfg && !(compute_budget.is_valid_unix_name cfg.jobserver_group) then
      'Error { message = "mantle-daemon jobserver_group must be a valid Unix group name" }
    else if std.record.has_field "chunk_affinity_enabled" cfg && !(std.is_bool cfg.chunk_affinity_enabled) then
      'Error { message = "mantle-daemon chunk_affinity_enabled must be a Bool" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/mantle-daemon",
        description = "Strictly zero-Nix Mantle persistent incremental DICE + .rmeta pipelining daemon (`mantle serve daemon` / `mantle-daemon.service`) with opt-in `mantle-omnibin.service` FUSE mount.",
        categories = ["build", "cache", "mantle", "daemon"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host mantle-daemon.service (with StateDirectory), /etc/kiln/mantle-daemon.json, pure-Nushell launcher, and opt-in mantle-omnibin.service.",
          },
        ],
      },
      packages = [
        "fuse3",
        "mantle-bin",
        "nushell",
      ],
      roles.host =
        {
          user
            | doc "Unprivileged user owning daemon_state_dir and running mantle-daemon.service."
            | onix.UnixName
            | default
            = "brittonr",
          group
            | doc "Primary group owning daemon_state_dir."
            | onix.UnixName
            | default
            = "brittonr",
          daemon_state_dir
            | doc "Persistent systemd StateDirectory for `mantle serve daemon` DICE dependency graph and .rmeta pipeline caches."
            | StateDirPath
            | default
            = "/var/lib/mantle-daemon",
          mantle_state_dir
            | doc "Canonical shared Mantle CA-store state directory (unified with mantle-fleet, onixos-builder, and onixos-converged)."
            | StateDirPath
            | default
            = "/var/lib/kiln-mantle/state",
          store_prefix
            | doc "Canonical Mantle store prefix passed to `mantle mount omnibin --store-prefix` (must stay /mantle/store)."
            | std.contract.from_predicate (fun v => v == "/mantle/store")
            | default
            = "/mantle/store",
          socket_path
            | doc "Unix domain socket path passed to `mantle serve daemon --socket`."
            | SafeAbsolutePath
            | default
            = "/run/mantle-daemon/mantled.sock",
          eval_listen_addr
            | doc "Loopback (or direct RFC1918 LAN) TCP bind address for incremental Nickel eval-daemon fallback (0.0.0.0 and CGNAT forbidden)."
            | EvalListenAddr
            | default
            = "127.0.0.1:7784",
          enable_dice_incremental
            | doc "Enable persistent incremental DICE evaluation and build graph memoization."
            | Bool
            | default
            = true,
          enable_rmeta_pipelining
            | doc "Enable pipelined Rust .rmeta emission so downstream crates begin compiling before upstream codegen finishes."
            | Bool
            | default
            = true,
          max_sessions
            | doc "Maximum warm incremental sessions retained in memory (1..=1024)."
            | onix.PositiveInteger
            | default
            = 256,
          max_concurrency
            | doc "Maximum concurrent build/eval workers (1..=128)."
            | onix.PositiveInteger
            | default
            = 8,
          jobserver_fifo_path
            | doc "Shared POSIX FIFO jobserver path created by `mantle serve daemon` (0o660) for unified host-wide GlobalBuildScheduler concurrency control (under /run/)."
            | compute_budget.JobserverFifoPath
            | default
            = compute_budget.default_jobserver_fifo,
          jobserver_group
            | doc "Shared Unix group owning the setgid 2775 jobserver runtime directory and 0660 jobserver FIFO for cross-service rw access (default 'wheel')."
            | onix.UnixName
            | default
            = compute_budget.default_jobserver_group,
          chunk_affinity_enabled
            | doc "Enable cache-coherent chunk affinity in `mantle serve daemon` (MANTLE_CHUNK_AFFINITY_ENABLED)."
            | Bool
            | default
            = true,
          cas_peers_file
            | doc "Direct-LAN Iroh CAS peer manifest path (/etc/kiln/mantle-cas-peers.json)."
            | SafeAbsolutePath
            | default
            = "/etc/kiln/mantle-cas-peers.json",
          remote_builders_file
            | doc "Declarative cross-arch direct-LAN Iroh remote builders manifest path (/etc/kiln/mantle-remote-builders.json)."
            | SafeAbsolutePath
            | default
            = "/etc/kiln/mantle-remote-builders.json",
          action_result_trust_file
            | doc "Shared mantle-action-result-v1 Ed25519 trust policy path (/etc/kiln/mantle-action-result-trust.json)."
            | SafeAbsolutePath
            | default
            = "/etc/kiln/mantle-action-result-trust.json",
          enable_omnibin
            | doc "Opt-in zero-install $PATH FUSE mount via mantle-omnibin.service (`mantle mount omnibin`). Default false so no mount is added unless explicitly enabled."
            | Bool
            | default
            = false,
          omnibin_mount_dir
            | doc "Mountpoint directory for opt-in mantle-omnibin.service FUSE zero-install PATH projection."
            | SafeAbsolutePath
            | default
            = "/run/mantle-omnibin",
          omnibin_packages
            | doc "Declarative zero-Nix binary packages tracked in /etc/kiln/mantle-daemon.json when enable_omnibin is true."
            | Array OmnibinPkg
            | default
            = ["mantle", "onix", "kiln", "molten"],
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
      let host_name = args.machine_name in
      let runtime_dir_name = "mantle-daemon" in
      let runtime_dir = "/run/%{runtime_dir_name}" in
      let daemon_config_file = "/etc/kiln/mantle-daemon.json" in
      let state_dir_base = fleet.state_dir_basename cfg.daemon_state_dir in
      let state_dir_service_opts =
        if state_dir_base != "" then
          {
            StateDirectory = state_dir_base,
            StateDirectoryMode = "0750",
          }
        else
          {}
      in
      let eff_jobserver_fifo =
        if std.record.has_field "jobserver_fifo_path" cfg then
          cfg.jobserver_fifo_path
        else
          compute_budget.default_jobserver_fifo
      in
      let eff_jobserver_group =
        if std.record.has_field "jobserver_group" cfg then
          cfg.jobserver_group
        else
          compute_budget.default_jobserver_group
      in
      let eff_chunk_affinity =
        if std.record.has_field "chunk_affinity_enabled" cfg then
          cfg.chunk_affinity_enabled
        else
          true
      in
      let jobserver_dir = compute_budget.jobserver_runtime_dir eff_jobserver_fifo in
      let jobserver_rw_path = compute_budget.jobserver_read_write_path eff_jobserver_fifo in
      let jobserver_tmpfiles =
        compute_budget.jobserver_daemon_tmpfiles_entries eff_jobserver_fifo cfg.user eff_jobserver_group
      in
      let scheduler_env_list =
        compute_budget.plane_scheduler_env_vars {
          global_scheduler_max_jobs = cfg.max_concurrency,
          jobserver_fifo_path = eff_jobserver_fifo,
          chunk_affinity_enabled = eff_chunk_affinity,
        }
        |> compute_budget.env_record_to_systemd_list
      in
      let daemon_config_json =
        std.serialize 'Json {
          schema = "kiln.mantle-daemon.v1",
          host = host_name,
          daemon_state_dir = cfg.daemon_state_dir,
          mantle_state_dir = cfg.mantle_state_dir,
          store_prefix = cfg.store_prefix,
          socket_path = cfg.socket_path,
          eval_listen_addr = cfg.eval_listen_addr,
          dice_incremental = cfg.enable_dice_incremental,
          rmeta_pipelining = cfg.enable_rmeta_pipelining,
          max_sessions = cfg.max_sessions,
          max_concurrency = cfg.max_concurrency,
          jobserver_fifo_path = eff_jobserver_fifo,
          chunk_affinity_enabled = eff_chunk_affinity,
          cas_peers_file = cfg.cas_peers_file,
          remote_builders_file = cfg.remote_builders_file,
          action_result_trust_file = cfg.action_result_trust_file,
          omnibin = {
            enabled = cfg.enable_omnibin,
            mount_dir = cfg.omnibin_mount_dir,
            store_prefix = cfg.store_prefix,
            packages = cfg.omnibin_packages,
          },
        }
        ++ "\n"
      in
      let launcher_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Managed by OnixOS module onix-core/mantle-daemon.
          # Probes `mantle serve daemon --help` and runs `mantle --state-dir <daemon_state_dir> serve daemon --socket <socket_path>`
          # (persistent incremental DICE + .rmeta pipelining daemon), falling back cleanly
          # to `mantle eval-daemon serve` on pre-upgrade binaries.
          let mantle_bin = %{fleet.nu_quote "%{p."mantle-bin"}/bin/mantle"}
          let daemon_state_dir = %{fleet.nu_quote cfg.daemon_state_dir}
          let mantle_state_dir = %{fleet.nu_quote cfg.mantle_state_dir}
          let socket_path = %{fleet.nu_quote cfg.socket_path}
          let eval_listen = %{fleet.nu_quote cfg.eval_listen_addr}
          let max_sessions = "%{std.to_string cfg.max_sessions}"

          let probe = (^$mantle_bin serve daemon --help | complete)
          if $probe.exit_code == 0 {
            ^$mantle_bin --state-dir $daemon_state_dir serve daemon --socket $socket_path
            exit $env.LAST_EXIT_CODE
          } else {
            mut eval_args = ["--state-dir", $mantle_state_dir, "eval-daemon", "serve", "--listen", $eval_listen, "--max-sessions", $max_sessions]
            if not ($eval_listen | str starts-with "127.0.0.1:") {
              $eval_args = ($eval_args | append "--allow-non-loopback")
            }
            ^$mantle_bin ...$eval_args
            exit $env.LAST_EXIT_CODE
          }
        "%
      in
      let env_vars = {
        MANTLE_DAEMON_SOCKET = cfg.socket_path,
        MANTLE_DAEMON_CONFIG = daemon_config_file,
        MANTLE_EVAL_DAEMON_ADDR = cfg.eval_listen_addr,
        ONIX_MANTLE_STATE_DIR = cfg.mantle_state_dir,
        KILN_MANTLE_STATE = cfg.mantle_state_dir,
        MANTLE_CAS_PEERS = cfg.cas_peers_file,
      }
      in
      let fish_env_lines =
        env_vars
        |> std.record.to_array
        |> std.array.map (fun entry => "set -gx %{entry.field} %{fleet.shell_arg entry.value}")
        |> std.string.join "\n"
      in
      let omnibin_tmpfiles =
        if cfg.enable_omnibin then
          ["d %{cfg.omnibin_mount_dir} 0755 %{cfg.user} %{cfg.group} -"]
        else
          []
      in
      let omnibin_units =
        if cfg.enable_omnibin then
          {
            "mantle-omnibin.service" = {
              sections = {
                Unit = {
                  Description = "Mantle zero-install omnibin FUSE PATH mount",
                  After = ["local-fs.target", "mantle-daemon.service"],
                  Wants = ["mantle-daemon.service"],
                  ConditionPathExists = "/dev/fuse",
                  StartLimitBurst = "5",
                  StartLimitIntervalSec = "60s",
                },
                Service = {
                  Type = "simple",
                  User = cfg.user,
                  Group = cfg.group,
                  Environment = [
                    "PATH=/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin",
                    "ONIX_MANTLE_STATE_DIR=%{cfg.mantle_state_dir}",
                    "KILN_MANTLE_STATE=%{cfg.mantle_state_dir}",
                    "MANTLE_CAS_PEERS=%{cfg.cas_peers_file}",
                  ],
                  ExecStartPre = "+%{p.nushell}/bin/nu --no-config-file -c \"try { ^fusermount3 -u %{cfg.omnibin_mount_dir} } catch {}; try { ^umount -l %{cfg.omnibin_mount_dir} } catch {}; mkdir %{cfg.omnibin_mount_dir}; ^chown %{cfg.user}:%{cfg.group} %{cfg.omnibin_mount_dir}\"",
                  ExecStart = "%{p."mantle-bin"}/bin/mantle --state-dir %{cfg.mantle_state_dir} mount omnibin --mountpoint %{cfg.omnibin_mount_dir} --store-prefix %{cfg.store_prefix}",
                  ExecStop = "-/run/wrappers/bin/fusermount3 -u %{cfg.omnibin_mount_dir}",
                  ExecStopPost = "-/run/wrappers/bin/fusermount3 -uz %{cfg.omnibin_mount_dir}",
                  Restart = "on-failure",
                  RestartSec = "5s",
                  TimeoutStartSec = "25s",
                  TimeoutStopSec = "30s",
                  MountFlags = "shared",
                  DeviceAllow = ["/dev/fuse rw"],
                  ReadWritePaths = [cfg.omnibin_mount_dir, "-%{cfg.mantle_state_dir}"],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let rw_paths =
        fleet.dedup_strings [
          cfg.daemon_state_dir,
          "-%{cfg.mantle_state_dir}",
          runtime_dir,
          jobserver_rw_path,
        ]
      in
      std.seq _validated {
        output.host = {
          packages = [p."mantle-bin", p.fuse3],
          environment = env_vars,
          tmpfiles =
            [
              "d %{cfg.daemon_state_dir} 0750 %{cfg.user} %{cfg.group} -",
              "d %{runtime_dir} 0750 %{cfg.user} %{cfg.group} -",
            ]
            @ jobserver_tmpfiles
            @ omnibin_tmpfiles,
          files = {
            "kiln/mantle-daemon.json".text = daemon_config_json,
            "kiln/mantle-daemon-launch.nu" = {
              text = launcher_nu,
              mode = "0755",
            },
            "fish/conf.d/onixos-mantle-daemon.fish".text =
              "# Fish does not read /etc/profile; export Mantle daemon environment variables.\n"
              ++ fish_env_lines
              ++ "\n",
          },
          units =
            {
              "mantle-daemon.service" = {
                sections = {
                  Unit = {
                    Description = "Mantle persistent incremental DICE + .rmeta pipelining daemon (mantle serve daemon)",
                    After = ["local-fs.target", "systemd-tmpfiles-setup.service", "network-online.target"],
                    Wants = ["network-online.target"],
                    StartLimitBurst = "5",
                    StartLimitIntervalSec = "60s",
                  },
                  Service =
                    {
                      Type = "simple",
                      User = cfg.user,
                      Group = cfg.group,
                      SupplementaryGroups = [eff_jobserver_group],
                      RuntimeDirectory = runtime_dir_name,
                      RuntimeDirectoryMode = "0750",
                      Environment =
                        [
                          "ONIX_MANTLE_STATE_DIR=%{cfg.mantle_state_dir}",
                          "KILN_MANTLE_STATE=%{cfg.mantle_state_dir}",
                          "MANTLE_CAS_PEERS=%{cfg.cas_peers_file}",
                          "MANTLE_REMOTE_BUILDERS_FILE=%{cfg.remote_builders_file}",
                          "MANTLE_ACTION_RESULT_TRUST_POLICY=%{cfg.action_result_trust_file}",
                        ]
                        @ scheduler_env_list,
                      ExecStartPre = "+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=%{jobserver_dir}",
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln/mantle-daemon-launch.nu",
                      Restart = "on-failure",
                      RestartSec = "5s",
                      TimeoutStartSec = "25s",
                      TimeoutStopSec = "30s",
                      KillSignal = "SIGTERM",
                      UMask = "0077",
                      NoNewPrivileges = "true",
                      PrivateTmp = "true",
                      RestrictSUIDSGID = "true",
                      LockPersonality = "true",
                      RestrictAddressFamilies = ["AF_UNIX", "AF_INET"],
                      ProtectSystem = "strict",
                      ReadWritePaths = rw_paths,
                    }
                    & state_dir_service_opts,
                },
                wanted_by = ["multi-user.target"],
              },
            }
            & omnibin_units,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        fuse3 = "/nix/store/00000000000000000000000000000000-fuse3",
        "mantle-bin" = "/nix/store/00000000000000000000000000000000-mantle-bin",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "mantle-daemon",
              role_name = 'host,
              instance_name = "mantle-daemon",
              machine_name = "aspen2",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let with_omnibin = run { enable_omnibin | force = true } in
      let lan_eval = run { eval_listen_addr | force = "192.168.1.130:7784" } in
      let custom_sched =
        run {
          max_concurrency | force = 4,
          jobserver_fifo_path | force = "/run/onix-sched/custom.fifo",
          jobserver_group | force = "builders",
          chunk_affinity_enabled | force = false,
        }
      in
      let sample_cfg = std.deserialize 'Json sample.files."kiln/mantle-daemon.json".text in
      let daemon_unit = sample.units."mantle-daemon.service" in
      let daemon_svc = daemon_unit.sections.Service in
      let custom_sched_svc = custom_sched.units."mantle-daemon.service".sections.Service in
      let launcher = sample.files."kiln/mantle-daemon-launch.nu".text in
      let lan_launcher = lan_eval.files."kiln/mantle-daemon-launch.nu".text in
      let omnibin_exec = with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStart in
      let plain_cfg = {
        user = "brittonr",
        group = "brittonr",
        daemon_state_dir = "/var/lib/mantle-daemon",
        mantle_state_dir = "/var/lib/kiln-mantle/state",
        store_prefix = "/mantle/store",
        socket_path = "/run/mantle-daemon/mantled.sock",
        eval_listen_addr = "127.0.0.1:7784",
        enable_dice_incremental = true,
        enable_rmeta_pipelining = true,
        max_sessions = 256,
        max_concurrency = 8,
        cas_peers_file = "/etc/kiln/mantle-cas-peers.json",
        remote_builders_file = "/etc/kiln/mantle-remote-builders.json",
        action_result_trust_file = "/etc/kiln/mantle-action-result-trust.json",
        enable_omnibin = false,
        omnibin_mount_dir = "/run/mantle-omnibin",
        omnibin_packages = ["mantle", "onix", "kiln", "molten"],
      }
      in
      let has_nix_pkg = fun pkg =>
        pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg
      in
      [
        # Strictly ZERO-NIX package surface & JSON-serializable defaults
        compute_budget.tests == true,
        interface.packages == ["fuse3", "mantle-bin", "nushell"],
        !(std.array.any has_nix_pkg interface.packages),
        std.is_string (std.serialize 'Json defaults),

        # Unified Mantle state-dir & daemon environment exports
        sample.environment.ONIX_MANTLE_STATE_DIR == "/var/lib/kiln-mantle/state",
        sample.environment.KILN_MANTLE_STATE == "/var/lib/kiln-mantle/state",
        sample.environment.MANTLE_CAS_PEERS == "/etc/kiln/mantle-cas-peers.json",
        sample.environment.MANTLE_DAEMON_SOCKET == "/run/mantle-daemon/mantled.sock",
        sample.environment.MANTLE_DAEMON_CONFIG == "/etc/kiln/mantle-daemon.json",
        sample.environment.MANTLE_EVAL_DAEMON_ADDR == "127.0.0.1:7784",

        # Config JSON & pure-Nushell launcher (probes `mantle serve daemon --help`, falls back cleanly to `eval-daemon serve`)
        sample_cfg.schema == "kiln.mantle-daemon.v1",
        sample_cfg.host == "aspen2",
        sample_cfg.store_prefix == "/mantle/store",
        sample_cfg.dice_incremental == true,
        sample_cfg.rmeta_pipelining == true,
        sample_cfg.mantle_state_dir == "/var/lib/kiln-mantle/state",
        sample_cfg.jobserver_fifo_path == "/run/mantle-scheduler/jobserver.fifo",
        sample_cfg.chunk_affinity_enabled == true,
        sample_cfg.remote_builders_file == "/etc/kiln/mantle-remote-builders.json",
        sample_cfg.action_result_trust_file == "/etc/kiln/mantle-action-result-trust.json",
        sample_cfg.omnibin.enabled == false,
        sample.files."kiln/mantle-daemon-launch.nu".mode == "0755",
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" launcher,
        std.string.contains "^$mantle_bin serve daemon --help | complete" launcher,
        std.string.contains "^$mantle_bin --state-dir $daemon_state_dir serve daemon --socket $socket_path" launcher,
        std.string.contains "\"eval-daemon\", \"serve\", \"--listen\", $eval_listen, \"--max-sessions\", $max_sessions" launcher,
        std.string.contains "--allow-non-loopback" launcher,
        std.string.contains "\"192.168.1.130:7784\"" lan_launcher,
        !(std.string.contains "/bin/mantled" launcher),
        !(std.string.contains "/bin/sh" launcher),
        !(std.string.contains "/bin/bash" launcher),

        # Systemd StateDirectory, RuntimeDirectory, live-switch jobserver 2775/0660 convergence, and hardening on mantle-daemon.service
        daemon_unit.wanted_by == ["multi-user.target"],
        std.array.elem "systemd-tmpfiles-setup.service" daemon_unit.sections.Unit.After,
        daemon_svc.Group == "brittonr",
        daemon_svc.SupplementaryGroups == ["wheel"],
        daemon_svc.ExecStartPre == "+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=/run/mantle-scheduler",
        daemon_svc.ExecStartPre == compute_budget.jobserver_tmpfiles_exec_start_pre sample_cfg.jobserver_fifo_path,
        std.array.elem "d /run/mantle-scheduler 2775 root wheel -" sample.tmpfiles,
        std.array.elem "z /run/mantle-scheduler 2775 root wheel -" sample.tmpfiles,
        std.array.elem "z /run/mantle-scheduler/jobserver.fifo 0660 brittonr wheel -" sample.tmpfiles,
        daemon_svc.StateDirectory == "mantle-daemon",
        daemon_svc.StateDirectoryMode == "0750",
        daemon_svc.RuntimeDirectory == "mantle-daemon",
        daemon_svc.ProtectSystem == "strict",
        daemon_svc.NoNewPrivileges == "true",
        std.array.elem "ONIX_MANTLE_STATE_DIR=/var/lib/kiln-mantle/state" daemon_svc.Environment,
        std.array.elem "MANTLE_CAS_PEERS=/etc/kiln/mantle-cas-peers.json" daemon_svc.Environment,
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=8" daemon_svc.Environment,
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/mantle-scheduler/jobserver.fifo" daemon_svc.Environment,
        std.array.elem "MANTLE_CHUNK_AFFINITY_ENABLED=1" daemon_svc.Environment,
        std.array.elem "/var/lib/mantle-daemon" daemon_svc.ReadWritePaths,
        std.array.elem "-/var/lib/kiln-mantle/state" daemon_svc.ReadWritePaths,
        std.array.elem "-/run/mantle-scheduler" daemon_svc.ReadWritePaths,
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_MAX_JOBS=4" custom_sched_svc.Environment,
        std.array.elem "MANTLE_GLOBAL_SCHEDULER_JOBSERVER_FIFO=/run/onix-sched/custom.fifo" custom_sched_svc.Environment,
        std.array.elem "MANTLE_CHUNK_AFFINITY_ENABLED=0" custom_sched_svc.Environment,
        std.array.elem "-/run/onix-sched" custom_sched_svc.ReadWritePaths,
        custom_sched_svc.SupplementaryGroups == ["builders"],
        custom_sched_svc.ExecStartPre == "+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=/run/onix-sched",
        std.array.elem "d /run/onix-sched 2775 root builders -" custom_sched.tmpfiles,
        std.array.elem "z /run/onix-sched 2775 root builders -" custom_sched.tmpfiles,
        std.array.elem "z /run/onix-sched/custom.fifo 0660 brittonr builders -" custom_sched.tmpfiles,

        # Opt-in mantle-omnibin.service: ABSENT by default, emitted with real --mountpoint & --store-prefix when enabled
        !(std.record.has_field "mantle-omnibin.service" sample.units),
        !(std.array.any (fun t => std.string.contains "mantle-omnibin" t) sample.tmpfiles),
        std.record.has_field "mantle-omnibin.service" with_omnibin.units,
        std.string.contains "mount omnibin --mountpoint /run/mantle-omnibin --store-prefix /mantle/store" omnibin_exec,
        !(std.string.contains "--manifest" omnibin_exec),
        std.array.elem "PATH=/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin" with_omnibin.units."mantle-omnibin.service".sections.Service.Environment,
        std.string.is_match "^\\+" with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStartPre,
        std.string.contains "/bin/nu --no-config-file -c" with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStartPre,
        std.string.contains "fusermount3 -u /run/mantle-omnibin" with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStartPre,
        std.string.contains "umount -l /run/mantle-omnibin" with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStartPre,
        std.string.contains "mkdir /run/mantle-omnibin" with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStartPre,
        std.string.contains "chown brittonr:brittonr /run/mantle-omnibin" with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStartPre,
        std.string.contains "fusermount3 -u /run/mantle-omnibin" with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStop,
        with_omnibin.units."mantle-omnibin.service".sections.Service.ExecStopPost == "-/run/wrappers/bin/fusermount3 -uz /run/mantle-omnibin",
        std.array.elem "d /run/mantle-omnibin 0755 brittonr brittonr -" with_omnibin.tmpfiles,

        # Zero Clan vars / dangling credentials
        credentials.assert_zero_clan_vars { host = sample },
        credentials.assert_no_dangling_credentials { host = sample },

        # Positive & negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { eval_listen_addr | force = "192.168.1.130:7784", enable_omnibin | force = true })),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { store_prefix | force = "/nix/store" }))
          "store_prefix",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { eval_listen_addr | force = "0.0.0.0:7784" }))
          "eval_listen_addr",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { eval_listen_addr | force = "100.82.25.30:7784" }))
          "eval_listen_addr",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { daemon_state_dir | force = "/nix/store/mantled" }))
          "daemon_state_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mantle_state_dir | force = "/tmp/mantle" }))
          "mantle_state_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { socket_path | force = "/run/../etc/mantled.sock" }))
          "socket_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { max_sessions | force = 0 }))
          "1..=1024",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { max_concurrency | force = 256 }))
          "1..=128",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { omnibin_packages | force = ["mantle", "nix-store"] }))
          "zero-Nix",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { omnibin_packages | force = ["mantle", "mantle"] }))
          "duplicates",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { private_key = "forbidden" }))
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { jobserver_fifo_path = "/tmp/bad.fifo" }))
          "jobserver_fifo_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { jobserver_fifo_path = "/run/secrets/jobserver.fifo" }))
          "jobserver_fifo_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { jobserver_fifo_path = "/run/mantle-scheduler/../escape.fifo" }))
          "jobserver_fifo_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { jobserver_group = "WHEEL-BAD" }))
          "jobserver_group",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { chunk_affinity_enabled = "yes" }))
          "chunk_affinity_enabled",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
