# Native Zero-Nix OnixOS `systemd-host` Kiln-on-Aspen CI Stack:
#   - `kiln-aspen-canary` (private operator-only Lattice workflow exchange +
#     Aspen host + 5 operator-only test oneshots)
#   - `kiln-aspen-radicle-ci` (production Seaglass source admission + path
#     watchers + durable Aspen host + Lattice exchange + status sync)
#   - `radicle-ci-broker.service` (routes to Aspen adapter; writes reports to
#     `/var/lib/radicle-ci/reports` served by `traefik-tailnet-proxy.ncl`'s
#     `radicle-ci-reports.service` with ZERO unit overlap)
#   - `radicle-seaglass-replicate.service` (pure-Nushell replication of reviewed
#     Seaglass revision into managed Radicle storage)
#
# Parity target:
#   - modules/kiln-aspen-canary/default.nix
#   - modules/kiln-aspen-radicle-ci/default.nix
#   - machines/britton-desktop/configuration.nix (`radicle-ci-broker` &
#     `radicle-seaglass-replicate`)
#
# Zero-Nix / pure-Nushell invariants:
#   - Zero `nix` / `nix-store` packages or runtime invocations.
#   - Zero Clan `vars/` artifacts.
#   - Pure Nickel + Nushell helpers (zero Bash/POSIX shell scripts).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r]*$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[ \\t\\r\\n'\"].*" v)
  in
  let is_radicle_rid = fun v =>
    std.is_string v && std.string.is_match "^rad:z[1-9A-HJ-NP-Za-km-z]+$" v
  in
  let is_hex40 = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{40}$" v
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let RadicleRid = std.contract.from_predicate is_radicle_rid in
  let Hex40 = std.contract.from_predicate is_hex40 in

  let _validate_settings_impl = fun cfg =>
    if cfg.route_mode != "aspen" && cfg.route_mode != "direct" then
      'Error { message = "kiln-aspen-ci: route_mode must be 'aspen' or 'direct'" }
    else if !(is_radicle_rid cfg.seaglass_rid) then
      'Error { message = "kiln-aspen-ci: seaglass_rid must be a valid rad:z... identifier" }
    else if !(is_hex40 cfg.seaglass_revision) then
      'Error { message = "kiln-aspen-ci: seaglass_revision must be a 40-char lowercase hex git commit" }
    else if !(is_hex40 cfg.seaglass_identity_revision) then
      'Error { message = "kiln-aspen-ci: seaglass_identity_revision must be a 40-char lowercase hex git commit" }
    else if cfg.canary_host_uid == cfg.canary_lattice_uid then
      'Error { message = "kiln-aspen-ci: canary_host_uid and canary_lattice_uid must be distinct" }
    else if cfg.prod_host_uid == cfg.prod_lattice_uid then
      'Error { message = "kiln-aspen-ci: prod_host_uid and prod_lattice_uid must be distinct" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/kiln-aspen-ci",
        description = "Zero-Nix native OnixOS Kiln-on-Aspen CI stack: kiln-aspen-canary, production kiln-aspen-radicle-ci, radicle-ci-broker, and radicle-seaglass-replicate (coordinating cleanly with traefik-tailnet-proxy's radicle-ci-reports).",
        categories = ["ci", "kiln", "aspen", "radicle"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host units, path watchers, isolated users/groups, and pure Nushell helpers for Kiln-on-Aspen CI and Radicle Seaglass replication.",
          },
        ],
      },
      packages = [
        "coreutils",
        "git",
        "kiln",
        "kiln-aspen-host",
        "lattice",
        "nushell",
        "radicle-ci-broker",
        "radicle-node",
      ],
      roles.host =
        {
          route_mode
            | doc "Radicle CI broker adapter routing mode: 'aspen' (durable Aspen host) or 'direct'."
            | SafeToken
            | default
            = "aspen",
          radicle_user | onix.UnixName | default = "radicle",
          radicle_group | onix.UnixName | default = "radicle",
          radicle_state_dir | AbsolutePath | default = "/var/lib/radicle",
          reports_dir
            | doc "Shared CI report directory (served read-only by traefik-tailnet-proxy's radicle-ci-reports.service)."
            | AbsolutePath
            | default
            = "/var/lib/radicle-ci/reports",
          reports_base_url
            | onix.NonEmptyString
            | default
            = "https://ci.onix.computer/reports",

          # Seaglass replication parameters
          seaglass_replicate_enable | Bool | default = true,
          seaglass_rid | RadicleRid | default = "rad:z3xXXCQXCTquvAawh41YYs8yC8xmk",
          seaglass_revision | Hex40 | default = "44ed329b09e472aa12866c8dceedbfb3526b25a1",
          seaglass_identity_revision | Hex40 | default = "34622578746c320714509e309233fc7df051d202",
          personal_radicle_home | AbsolutePath | default = "/home/brittonr/.radicle",
          personal_radicle_node_id | SafeToken | default = "z6MksnXbFoE8zkCkGWhHc8zuxpnEUhrJHv2KECRV4GSv9gkx",
          ci_status_namespace_node_id | SafeToken | default = "z6MksnXbFoE8zkCkGWhHc8zuxpnEUhrJHv2KECRV4GSv9gkx",

          # kiln-aspen-canary settings
          canary_enable | Bool | default = true,
          canary_runtime_name | SafeToken | default = "kiln-aspen-canary",
          canary_host_uid | std.number.Nat | default = 961,
          canary_lattice_uid | std.number.Nat | default = 962,
          canary_host_state_dir | AbsolutePath | default = "/var/lib/kiln-aspen-canary/host",
          canary_lattice_state_dir | AbsolutePath | default = "/var/lib/kiln-aspen-canary/lattice",
          canary_max_requests | onix.PositiveInteger | default = 16,
          canary_timeout_ms | onix.PositiveInteger | default = 60000,

          # kiln-aspen-radicle-ci production settings
          prod_enable | Bool | default = true,
          prod_runtime_name | SafeToken | default = "kiln-aspen-radicle-ci",
          prod_host_uid | std.number.Nat | default = 963,
          prod_lattice_uid | std.number.Nat | default = 964,
          prod_host_state_dir | AbsolutePath | default = "/var/lib/kiln-aspen-radicle-ci/host",
          prod_lattice_state_dir | AbsolutePath | default = "/var/lib/kiln-aspen-radicle-ci/lattice",
          prod_source_view | AbsolutePath | default = "/var/lib/kiln-aspen-radicle-ci/source-view",
          prod_max_requests | onix.PositiveInteger | default = 64,
          prod_timeout_ms | onix.PositiveInteger | default = 7200000,

          # radicle-ci-broker settings
          broker_enable | Bool | default = true,
          broker_max_run_time | SafeToken | default = "2h",
          broker_concurrent_adapters | onix.PositiveInteger | default = 1,
          broker_memory_max | SafeToken | default = "24G",
          broker_cpu_quota | SafeToken | default = "800%",
          broker_max_output_bytes | onix.PositiveInteger | default = 8388608,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in

      let seaglass_storage_name = std.string.replace "rad:" "" cfg.seaglass_rid in
      let seaglass_storage_path = "%{cfg.radicle_state_dir}/storage/%{seaglass_storage_name}" in

      let canary_rt = cfg.canary_runtime_name in
      let canary_run_dir = "/run/%{canary_rt}" in
      let canary_host_user = "%{canary_rt}-host" in
      let canary_lattice_user = "%{canary_rt}-lattice" in
      let canary_group = canary_rt in
      let canary_lattice_sock = "%{canary_run_dir}/lattice.sock" in
      let canary_aspen_sock = "%{canary_run_dir}/aspen.sock" in

      let prod_rt = cfg.prod_runtime_name in
      let prod_run_dir = "/run/%{prod_rt}" in
      let prod_internal_dir = "%{prod_run_dir}/internal" in
      let prod_ingress_dir = "%{prod_run_dir}/ingress" in
      let prod_host_user = "%{prod_rt}-host" in
      let prod_lattice_user = "%{prod_rt}-lattice" in
      let prod_lattice_sock = "%{prod_internal_dir}/lattice.sock" in
      let prod_aspen_sock = "%{prod_ingress_dir}/aspen.sock" in

      let mk_stale_socket_guard_nu = fun sock_path owner_label => m%"
        #!%{p.nushell}/bin/nu
        let sock = %{nu_quote sock_path}
        if not ($sock | path exists) {
          exit 0
        }
        let info = (try { $sock | path type } catch { "" })
        if $info != "socket" {
          print -e "%{owner_label} socket path exists and is not a socket: ($sock)"
          exit 1
        }
        rm -f $sock
      "% in

      let mk_grant_socket_nu = fun sock_path grp mode_str => m%"
        #!%{p.nushell}/bin/nu
        let sock = %{nu_quote sock_path}
        for _ in 1..100 {
          if ($sock | path exists) {
            ^%{p.coreutils}/bin/chgrp %{grp} $sock
            ^%{p.coreutils}/bin/chmod %{mode_str} $sock
            exit 0
          }
          sleep 50ms
        }
        print -e $"Socket did not become ready: ($sock)"
        exit 1
      "% in

      let source_admit_nu = m%"
        #!%{p.nushell}/bin/nu
        let src = %{nu_quote seaglass_storage_path}
        let view = %{nu_quote cfg.prod_source_view}
        if not ($src | path exists) {
          print -e $"kiln-aspen-radicle-ci-source: repository missing at ($src)"
          exit 1
        }
        mkdir $view
        ^%{p.git}/bin/git --git-dir $src rev-parse --verify HEAD | complete | ignore
        ^%{p.coreutils}/bin/cp -a $"($src)/." $view
        ^%{p.coreutils}/bin/chmod -R a+rX,go-w $view
      "% in

      let seaglass_replicate_nu = m%"
        #!%{p.nushell}/bin/nu
        let personal_home = %{nu_quote cfg.personal_radicle_home}
        let personal_sock = ($personal_home | path join "node" "control.sock")
        let managed_home = %{nu_quote cfg.radicle_state_dir}
        let personal_nid = %{nu_quote cfg.personal_radicle_node_id}
        let rid = %{nu_quote cfg.seaglass_rid}
        let expected_rev = %{nu_quote cfg.seaglass_revision}
        let expected_id_rev = %{nu_quote cfg.seaglass_identity_revision}
        let repo_path = %{nu_quote seaglass_storage_path}

        mut personal_addr = ""
        for _ in 1..24 {
          let st = (with-env { RAD_HOME: $personal_home, RAD_SOCKET: $personal_sock } {
            ^%{p."radicle-node"}/bin/rad node status | complete
          })
          if $st.exit_code == 0 {
            let matched = ($st.stdout | parse --regex "listening for inbound connections on (?<addr>[^ ]+)\\.")
            if ($matched | is-not-empty) {
              $personal_addr = ($matched | last | get addr | str trim)
              break
            }
          }
          sleep 5sec
        }
        if ($personal_addr | is-empty) {
          print -e "personal Radicle node address did not become available"
          exit 1
        }

        let resolved_addr = $personal_addr
        with-env { RAD_HOME: $managed_home } {
          ^%{p."radicle-node"}/bin/rad node connect --timeout 30s $"($personal_nid)@($resolved_addr)"
          ^%{p."radicle-node"}/bin/rad seed --scope all --from $personal_nid --timeout 2min $rid
        }

        if not ($repo_path | path exists) {
          print -e $"managed Radicle storage missing: ($repo_path)"
          exit 1
        }
        ^%{p.git}/bin/git --git-dir $repo_path cat-file -e $"($expected_rev)^{commit}"
        let observed_id = (^%{p.git}/bin/git --git-dir $repo_path rev-parse refs/rad/id | str trim)
        if $observed_id != $expected_id_rev {
          print -e $"unexpected Seaglass identity revision: ($observed_id) != ($expected_id_rev)"
          exit 1
        }
        print "replicated the reviewed Seaglass revision into managed Radicle storage"
      "% in

      let canary_lattice_config_ncl = m%"
        {
          data_dir = %{nu_quote cfg.canary_lattice_state_dir},
          shell = %{nu_quote "%{p.nushell}/bin/nu"},
        }
      "% in
      let canary_handler_profile_ncl = m%"
        {
          host_uid = %{std.to_string cfg.canary_host_uid},
          socket_path = %{nu_quote canary_lattice_sock},
          maximum_connections = 65536,
        }
      "% in
      let canary_radicle_profile_json =
        std.serialize 'Json {
          host_uid = cfg.canary_host_uid,
          socket_path = canary_lattice_sock,
          replay_database_path = "%{cfg.canary_host_state_dir}/replay.sqlite",
          maximum_polls = 4095,
        }
      in
      let prod_lattice_config_ncl = m%"
        {
          data_dir = %{nu_quote cfg.prod_lattice_state_dir},
          shell = %{nu_quote "%{p.nushell}/bin/nu"},
        }
      "% in
      let prod_handler_profile_ncl = m%"
        {
          host_uid = %{std.to_string cfg.prod_host_uid},
          socket_path = %{nu_quote prod_lattice_sock},
          maximum_connections = 65536,
        }
      "% in
      let prod_radicle_profile_json =
        std.serialize 'Json {
          host_uid = cfg.prod_host_uid,
          socket_path = prod_lattice_sock,
          source_view = cfg.prod_source_view,
          report_view = cfg.reports_dir,
          replay_database_path = "%{cfg.prod_host_state_dir}/replay.sqlite",
        }
      in
      let aspen_runtime_profile_json =
        std.serialize 'Json {
          schema = "kiln.aspen-runtime-profile.v1",
          mode = "durable",
          fail_closed = true,
        }
      in
      let broker_config_yaml =
        let adapter_cmd =
          if cfg.route_mode == "aspen" then
            "%{p.kiln}/bin/kiln-aspen-adapter"
          else
            "%{p.kiln}/bin/kiln-adapter-radicle"
        in
        std.serialize 'Yaml {
          max_run_time = cfg.broker_max_run_time,
          concurrent_adapters = cfg.broker_concurrent_adapters,
          adapters = {
            kiln = {
              command = adapter_cmd,
              env = {
                KILN_ADAPTER_PROTOCOL = "defelo",
                KILN_ASPEN_SOCKET = prod_aspen_sock,
                KILN_REPORT_DIR = cfg.reports_dir,
                KILN_REPORT_BASE_URL = cfg.reports_base_url,
                KILN_MAX_OUTPUT_BYTES = std.to_string cfg.broker_max_output_bytes,
                PATH = "%{p.coreutils}/bin:%{p.git}/bin:/run/current-system/sw/bin",
              },
            },
          },
          triggers = [
            {
              adapter = "kiln",
              filters = [
                {
                  And = [
                    { Repository = cfg.seaglass_rid },
                    "DefaultBranch",
                  ],
                },
              ],
            },
          ],
        }
      in

      let canary_units =
        if cfg.canary_enable then
          {
            "%{canary_rt}-lattice.service" = {
              sections = {
                Unit = {
                  Description = "Exact Lattice workflow exchange for %{canary_rt}",
                  Before = "%{canary_rt}-host.service",
                },
                Service = {
                  Type = "exec",
                  User = canary_lattice_user,
                  Group = canary_group,
                  WorkingDirectory = cfg.canary_lattice_state_dir,
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/canary-rm-lattice-sock.nu",
                  ExecStart = "%{p.lattice}/bin/lattice --config /etc/kiln-aspen-ci/canary-lattice-config.ncl workflow-exchange serve --profile /etc/kiln-aspen-ci/canary-handler-profile.ncl",
                  ExecStartPost = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/canary-grant-lattice-sock.nu",
                  ReadWritePaths = [cfg.canary_lattice_state_dir, canary_run_dir],
                  MemoryMax = "4G",
                  CPUQuota = "200%",
                  TasksMax = "256",
                  Restart = "on-failure",
                  RestartSec = "5s",
                  TimeoutStopSec = "45s",
                  UMask = "0007",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  InaccessiblePaths = ["/var/lib/radicle", "/var/lib/radicle-ci", "/root", "/home"],
                },
              },
              wanted_by = ["multi-user.target"],
            },
            "%{canary_rt}-host.service" = {
              sections = {
                Unit = {
                  Description = "Kiln semantics hosted by Aspen for %{canary_rt}",
                  After = "%{canary_rt}-lattice.service",
                  Requires = "%{canary_rt}-lattice.service",
                },
                Service = {
                  Type = "exec",
                  User = canary_host_user,
                  Group = canary_group,
                  WorkingDirectory = cfg.canary_host_state_dir,
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/canary-rm-aspen-sock.nu",
                  ExecStart = "%{p."kiln-aspen-host"}/bin/kiln-aspen-host --aspen-profile /etc/kiln-aspen-ci/aspen-profile.json --radicle-profile /etc/kiln-aspen-ci/canary-radicle-profile.json --socket %{canary_aspen_sock} --extension %{p.kiln}/bin/kiln-aspen-extension --state-root %{cfg.canary_host_state_dir} --max-requests %{std.to_string cfg.canary_max_requests} --timeout-ms %{std.to_string cfg.canary_timeout_ms}",
                  ReadWritePaths = [cfg.canary_host_state_dir, canary_run_dir],
                  MemoryMax = "8G",
                  CPUQuota = "400%",
                  TasksMax = "512",
                  Restart = "no",
                  TimeoutStopSec = "45s",
                  UMask = "0007",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let prod_units =
        if cfg.prod_enable then
          {
            "%{prod_rt}-source.service" = {
              sections = {
                Unit = {
                  Description = "Admit the exact read-only Seaglass repository view for %{prod_rt}",
                  After = "radicle-node.service",
                  Before = "%{prod_rt}-lattice.service",
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "true",
                  User = "root",
                  Group = "root",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/prod-source-admit.nu",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  ReadOnlyPaths = [cfg.radicle_state_dir],
                  ReadWritePaths = [cfg.prod_source_view],
                },
              },
            },
            "%{prod_rt}-source-refresh.service" = {
              sections = {
                Unit = {
                  Description = "Refresh Seaglass source-view admission after repository mutation for %{prod_rt}",
                  After = "%{prod_rt}-source.service",
                  Requires = "%{prod_rt}-source.service",
                },
                Service = {
                  Type = "oneshot",
                  User = "root",
                  Group = "root",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/prod-source-admit.nu",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  ReadOnlyPaths = [cfg.radicle_state_dir],
                  ReadWritePaths = [cfg.prod_source_view],
                },
              },
            },
            "%{prod_rt}-source-refresh.path" = {
              sections = {
                Unit = {
                  Description = "Watch admitted Seaglass objects and refs for %{prod_rt}",
                  After = "%{prod_rt}-source.service",
                  Wants = "%{prod_rt}-source.service",
                },
                Path = {
                  Unit = "%{prod_rt}-source-refresh.service",
                  PathModified = [
                    "%{seaglass_storage_path}/objects/pack",
                    "%{seaglass_storage_path}/refs/heads/master",
                  ],
                },
              },
              wanted_by = ["multi-user.target"],
            },
            "%{prod_rt}-status-sync.service" = {
              sections = {
                Unit = {
                  Description = "Propagate admitted CI status to connected peers for %{prod_rt}",
                  After = "radicle-node.service",
                },
                Service = {
                  Type = "oneshot",
                  User = cfg.radicle_user,
                  Group = cfg.radicle_group,
                  Environment = [
                    "HOME=%{cfg.radicle_state_dir}",
                    "RAD_HOME=%{cfg.radicle_state_dir}",
                  ],
                  ExecStart = "%{p."radicle-node"}/bin/rad sync --timeout 30s %{cfg.seaglass_rid}",
                  RuntimeMaxSec = "60s",
                  MemoryMax = "512M",
                  CPUQuota = "100%",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  PrivateDevices = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  RestrictAddressFamilies = ["AF_UNIX"],
                  ReadWritePaths = ["%{cfg.radicle_state_dir}/.cache"],
                },
              },
            },
            "%{prod_rt}-status-sync.path" = {
              sections = {
                Unit = {
                  Description = "Watch CI status signed refs for %{prod_rt}",
                  After = "radicle-node.service",
                },
                Path = {
                  Unit = "%{prod_rt}-status-sync.service",
                  PathChanged = [
                    "%{seaglass_storage_path}/refs/namespaces/%{cfg.ci_status_namespace_node_id}/refs/rad/sigrefs",
                  ],
                },
              },
              wanted_by = ["multi-user.target"],
            },
            "%{prod_rt}-lattice.service" = {
              sections = {
                Unit = {
                  Description = "Exact production Lattice workflow exchange for %{prod_rt}",
                  After = "%{prod_rt}-source.service",
                  Requires = "%{prod_rt}-source.service",
                  Before = "%{prod_rt}-host.service",
                },
                Service = {
                  Type = "exec",
                  User = prod_lattice_user,
                  Group = prod_lattice_user,
                  WorkingDirectory = cfg.prod_lattice_state_dir,
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/prod-rm-lattice-sock.nu",
                  ExecStart = "%{p.lattice}/bin/lattice --config /etc/kiln-aspen-ci/prod-lattice-config.ncl workflow-exchange serve --profile /etc/kiln-aspen-ci/prod-handler-profile.ncl",
                  ExecStartPost = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/prod-grant-lattice-sock.nu",
                  ReadOnlyPaths = [cfg.prod_source_view],
                  ReadWritePaths = [cfg.prod_lattice_state_dir, prod_internal_dir, cfg.reports_dir],
                  MemoryMax = "4G",
                  CPUQuota = "200%",
                  TasksMax = "256",
                  Restart = "on-failure",
                  RestartSec = "5s",
                  TimeoutStopSec = "45s",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                },
              },
              wanted_by = ["multi-user.target"],
            },
            "%{prod_rt}-host.service" = {
              sections = {
                Unit = {
                  Description = "Durable production Kiln semantics hosted by Aspen for %{prod_rt}",
                  After = "%{prod_rt}-lattice.service",
                  Wants = "%{prod_rt}-lattice.service",
                },
                Service = {
                  Type = "exec",
                  User = prod_host_user,
                  Group = prod_host_user,
                  WorkingDirectory = cfg.prod_host_state_dir,
                  ExecCondition = "%{p."kiln-aspen-host"}/bin/kiln-aspen-host --preflight --state-root %{cfg.prod_host_state_dir}",
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/prod-rm-aspen-sock.nu",
                  ExecStart = "%{p."kiln-aspen-host"}/bin/kiln-aspen-host --aspen-profile /etc/kiln-aspen-ci/aspen-profile.json --radicle-profile /etc/kiln-aspen-ci/prod-radicle-profile.json --socket %{prod_aspen_sock} --extension %{p.kiln}/bin/kiln-aspen-extension --state-root %{cfg.prod_host_state_dir} --max-requests %{std.to_string cfg.prod_max_requests} --timeout-ms %{std.to_string cfg.prod_timeout_ms} --poll-interval-ms 250",
                  ExecStartPost = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/prod-grant-aspen-sock.nu",
                  ReadWritePaths = [cfg.prod_host_state_dir, prod_ingress_dir, prod_internal_dir],
                  MemoryMax = "8G",
                  CPUQuota = "400%",
                  TasksMax = "512",
                  Restart = "always",
                  RestartPreventExitStatus = "78",
                  RestartSec = "5s",
                  TimeoutStopSec = "45s",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let broker_unit =
        if cfg.broker_enable then
          let aspen_dep =
            if cfg.prod_enable && cfg.route_mode == "aspen" then
              {
                After = ["network-online.target", "radicle-node.service", "%{prod_rt}-host.service"],
                BindsTo = "%{prod_rt}-host.service",
              }
            else
              {
                After = ["network-online.target", "radicle-node.service"],
              }
          in
          {
            "radicle-ci-broker.service" = {
              sections = {
                Unit =
                  {
                    Description = "Radicle CI Broker (Kiln-on-Aspen adapter)",
                    Wants = ["network-online.target", "radicle-node.service"],
                  }
                  & aspen_dep,
                Service = {
                  Type = "simple",
                  User = cfg.radicle_user,
                  Group = cfg.radicle_group,
                  Environment = [
                    "RAD_HOME=%{cfg.radicle_state_dir}",
                    "HOME=%{cfg.radicle_state_dir}",
                  ],
                  ExecStart = "%{p."radicle-ci-broker"}/bin/cib --config /etc/radicle-ci/broker.yaml process-events",
                  MemoryMax = cfg.broker_memory_max,
                  CPUQuota = cfg.broker_cpu_quota,
                  Restart = "on-failure",
                  RestartSec = "5s",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = [cfg.radicle_state_dir, cfg.reports_dir],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let replicate_unit =
        if cfg.seaglass_replicate_enable then
          {
            "radicle-seaglass-replicate.service" = {
              sections = {
                Unit = {
                  Description = "Replicate private Seaglass source into managed Radicle storage",
                  After = ["network-online.target", "radicle-node.service"],
                  Wants = ["network-online.target"],
                  Requires = "radicle-node.service",
                  RequiresMountsFor = cfg.radicle_state_dir,
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "true",
                  User = "root",
                  Group = "root",
                  WorkingDirectory = cfg.radicle_state_dir,
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-aspen-ci/bin/seaglass-replicate.nu",
                  ReadWritePaths = [cfg.radicle_state_dir],
                  AmbientCapabilities = ["CAP_DAC_OVERRIDE", "CAP_DAC_READ_SEARCH"],
                  CapabilityBoundingSet = ["CAP_DAC_OVERRIDE", "CAP_DAC_READ_SEARCH"],
                  InaccessiblePaths = ["/run/secrets"],
                  LockPersonality = "true",
                  NoNewPrivileges = "true",
                  PrivateDevices = "true",
                  PrivateTmp = "true",
                  ProtectClock = "true",
                  ProtectControlGroups = "true",
                  ProtectHome = "read-only",
                  ProtectHostname = "true",
                  ProtectKernelLogs = "true",
                  ProtectKernelModules = "true",
                  ProtectKernelTunables = "true",
                  ProtectSystem = "strict",
                  RemoveIPC = "true",
                  RestrictAddressFamilies = ["AF_INET", "AF_UNIX"],
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  RestrictSUIDSGID = "true",
                  SocketBindDeny = "any",
                  SystemCallArchitectures = "native",
                  UMask = "0077",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      {
        output.host = {
          groups =
            (if cfg.canary_enable then std.record.from_array [{ field = canary_group, value = {} }] else {})
            & (
              if cfg.prod_enable then
                std.record.from_array [
                  { field = prod_host_user, value = {} },
                  { field = prod_lattice_user, value = {} },
                ]
              else
                {}
            ),
          users =
            (
              if cfg.canary_enable then
                std.record.from_array [
                  { field = canary_host_user, value = { uid = cfg.canary_host_uid, group = canary_group, home = cfg.canary_host_state_dir, description = "Kiln Aspen canary host" } },
                  { field = canary_lattice_user, value = { uid = cfg.canary_lattice_uid, group = canary_group, home = cfg.canary_lattice_state_dir, description = "Kiln Aspen canary Lattice exchange" } },
                ]
              else
                {}
            )
            & (
              if cfg.prod_enable then
                std.record.from_array [
                  { field = prod_host_user, value = { uid = cfg.prod_host_uid, group = prod_host_user, home = cfg.prod_host_state_dir, description = "Kiln Aspen Radicle CI host" } },
                  { field = prod_lattice_user, value = { uid = cfg.prod_lattice_uid, group = prod_lattice_user, home = cfg.prod_lattice_state_dir, description = "Kiln Aspen Radicle CI Lattice exchange" } },
                ]
              else
                {}
            ),
          packages = [
            p.kiln,
            p."kiln-aspen-host",
            p.lattice,
            p."radicle-ci-broker",
            p."radicle-node",
            p.nushell,
          ],
          tmpfiles =
            (
              if cfg.canary_enable then
                [
                  "d %{cfg.canary_host_state_dir} 0700 %{canary_host_user} %{canary_group} -",
                  "d %{cfg.canary_host_state_dir}/receipts 0700 %{canary_host_user} %{canary_group} -",
                  "d %{cfg.canary_lattice_state_dir} 0700 %{canary_lattice_user} %{canary_group} -",
                  "d %{canary_run_dir} 0770 %{canary_lattice_user} %{canary_group} -",
                ]
              else
                []
            )
            @ (
              if cfg.prod_enable then
                [
                  "d %{cfg.prod_host_state_dir} 0700 %{prod_host_user} %{prod_host_user} -",
                  "d %{cfg.prod_lattice_state_dir} 0700 %{prod_lattice_user} %{prod_lattice_user} -",
                  "d %{cfg.prod_source_view} 0755 root root -",
                  "d %{prod_run_dir} 0755 root root -",
                  "d %{prod_internal_dir} 0770 %{prod_lattice_user} %{prod_host_user} -",
                  "d %{prod_ingress_dir} 0770 %{prod_host_user} %{cfg.radicle_group} -",
                ]
              else
                []
            ),
          files = {
            "radicle-ci/broker.yaml".text = broker_config_yaml,
            "kiln-aspen-ci/aspen-profile.json".text = aspen_runtime_profile_json,
            "kiln-aspen-ci/canary-lattice-config.ncl".text = canary_lattice_config_ncl,
            "kiln-aspen-ci/canary-handler-profile.ncl".text = canary_handler_profile_ncl,
            "kiln-aspen-ci/canary-radicle-profile.json".text = canary_radicle_profile_json,
            "kiln-aspen-ci/prod-lattice-config.ncl".text = prod_lattice_config_ncl,
            "kiln-aspen-ci/prod-handler-profile.ncl".text = prod_handler_profile_ncl,
            "kiln-aspen-ci/prod-radicle-profile.json".text = prod_radicle_profile_json,
            "kiln-aspen-ci/bin/canary-rm-lattice-sock.nu" = { text = mk_stale_socket_guard_nu canary_lattice_sock "canary-lattice", mode = "0755" },
            "kiln-aspen-ci/bin/canary-rm-aspen-sock.nu" = { text = mk_stale_socket_guard_nu canary_aspen_sock "canary-aspen", mode = "0755" },
            "kiln-aspen-ci/bin/canary-grant-lattice-sock.nu" = { text = mk_grant_socket_nu canary_lattice_sock canary_group "0660", mode = "0755" },
            "kiln-aspen-ci/bin/prod-rm-lattice-sock.nu" = { text = mk_stale_socket_guard_nu prod_lattice_sock "prod-lattice", mode = "0755" },
            "kiln-aspen-ci/bin/prod-rm-aspen-sock.nu" = { text = mk_stale_socket_guard_nu prod_aspen_sock "prod-aspen", mode = "0755" },
            "kiln-aspen-ci/bin/prod-grant-lattice-sock.nu" = { text = mk_grant_socket_nu prod_lattice_sock prod_host_user "0660", mode = "0755" },
            "kiln-aspen-ci/bin/prod-grant-aspen-sock.nu" = { text = mk_grant_socket_nu prod_aspen_sock cfg.radicle_group "0660", mode = "0755" },
            "kiln-aspen-ci/bin/prod-source-admit.nu" = { text = source_admit_nu, mode = "0755" },
            "kiln-aspen-ci/bin/seaglass-replicate.nu" = { text = seaglass_replicate_nu, mode = "0755" },
          },
          units =
            canary_units
            & prod_units
            & broker_unit
            & replicate_unit,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        git = "/nix/store/00000000000000000000000000000000-git",
        kiln = "/nix/store/00000000000000000000000000000000-kiln",
        "kiln-aspen-host" = "/nix/store/00000000000000000000000000000000-kiln-aspen-host",
        lattice = "/nix/store/00000000000000000000000000000000-lattice",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        "radicle-ci-broker" = "/nix/store/00000000000000000000000000000000-radicle-ci-broker",
        "radicle-node" = "/nix/store/00000000000000000000000000000000-radicle-node",
      }
      in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "kiln-aspen-ci",
              role_name = 'host,
              instance_name = "kiln-aspen-ci",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let sample = sample_out.host | onix.host.HostOutput in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sample_out,
        credentials.assert_zero_clan_vars sample_out,
        !(std.record.has_field "artifacts" sample_out),

        # Canary + production Kiln-on-Aspen + broker + Seaglass replication; no radicle-ci-reports conflict
        std.record.has_field "kiln-aspen-canary-lattice.service" sample.units,
        std.record.has_field "kiln-aspen-canary-host.service" sample.units,
        std.record.has_field "kiln-aspen-radicle-ci-source.service" sample.units,
        std.record.has_field "kiln-aspen-radicle-ci-source-refresh.path" sample.units,
        std.record.has_field "kiln-aspen-radicle-ci-status-sync.path" sample.units,
        std.record.has_field "kiln-aspen-radicle-ci-lattice.service" sample.units,
        std.record.has_field "kiln-aspen-radicle-ci-host.service" sample.units,
        std.record.has_field "radicle-ci-broker.service" sample.units,
        sample.units."radicle-ci-broker.service".sections.Unit.BindsTo == "kiln-aspen-radicle-ci-host.service",
        std.record.has_field "radicle-seaglass-replicate.service" sample.units,
        !(std.record.has_field "radicle-ci-reports.service" sample.units),

        # Negative contract tests
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { route_mode | force = "legacy" }))
          "route_mode must be",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { canary_host_uid | force = 961, canary_lattice_uid | force = 961 }))
          "must be distinct",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
