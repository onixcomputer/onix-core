# Kiln Fleet agent host on OnixOS systemd-host: headless `herdr --session kiln`
# server for coordinator-dispatched agents, periodic OnixOS generation and unit
# health heartbeat to the Kiln coordinator, hourly stale Cargo target disk GC,
# restricted SSH git-upload-pack guard for Kiln worktrees, and the `kiln-fleet`
# + `omp` CLI packages.
#
# Parity target: modules/kiln-fleet/agent-host.nix + modules/kiln-fleet/client.nix
# + inventory/services/services.ncl (`omp-agents`).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let AbsolutePath =
    std.contract.from_predicate (fun v =>
      std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
    )
  in
  let CoordinatorUrl =
    std.contract.from_predicate (fun v =>
      std.is_string v && std.string.is_match "^(https?|iroh)://[^\\s]+$" v
    )
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/kiln-fleet-agent",
        description = "Kiln Fleet agent host: headless herdr kiln session, OnixOS generation/health heartbeat, disk-gc timer, worktree upload-pack guard, kiln-fleet CLI, and omp.",
        categories = ["fleet", "agents", "kiln"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/kiln-fleet/agent-host.nix and modules/kiln-fleet/client.nix; this module emits the native OnixOS systemd-host units and Nushell helpers.",
          },
        ],
      },
      packages = [
        "coreutils",
        "curl",
        "git",
        "herdr",
        "kiln",
        "kiln-branchfs-fuse",
        "kiln-fleet",
        "nushell",
        "omp",
        "systemd",
      ],
      roles.host = {
        user
          | doc "Account running the headless herdr session, dispatched agents, and disk-gc."
          | onix.UnixName
          | default
          = "brittonr",
        group
          | doc "Primary group for the agent account."
          | onix.UnixName
          | default
          = "brittonr",
        uid
          | doc "Numeric UID of the agent account (used for XDG_RUNTIME_DIR)."
          | std.number.Nat
          | default
          = 1555,
        home
          | doc "Home directory of the agent account."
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
          | onix.NonEmptyString
          | default
          = "kiln",
        coordinator_url
          | doc "Kiln Fleet coordinator endpoint URL (iroh://<hex>@<ip:port> or http://127.0.0.1:8095)."
          | CoordinatorUrl
          | default
          = "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:9421",
        iroh_key_file
          | doc "Path to the host's persisted Ed25519 Iroh secret key for authenticated kiln-fleet QUIC RPC (rejects raw /run/secrets/...)."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/kiln-fleet/iroh-secret.key",
        manage_state_dir
          | doc "Create /var/lib/kiln-fleet via tmpfiles as 0755 root:root (set false when kiln-fleet-cluster owns /var/lib/kiln-fleet)."
          | Bool
          | default
          = true,
        worktree_root
          | doc "Absolute directory under which Kiln agent worktrees live and git-upload-pack is permitted."
          | AbsolutePath
          | default
          = "/home/brittonr/.local/state/kiln-fleet/worktrees",
        required_units
          | doc "Systemd units checked by kiln-fleet-status-reporter to determine ready/smoke_passed health."
          | Array onix.NonEmptyString
          | default
          = [
            "herdr-kiln.service",
            "mantle-rust-cache.service",
            "mantle-cas-http.service",
          ],
        disk_gc_calendar
          | doc "systemd OnCalendar schedule for kiln-disk-gc.timer."
          | onix.NonEmptyString
          | default
          = "hourly",
        disk_gc_max_age_hours
          | doc "Minimum age in hours of /tmp scratch Cargo targets before deletion."
          | onix.PositiveInteger
          | default
          = 24,
        disk_gc_cargo_target_max_age_hours
          | doc "Minimum age in hours of dated ~/.cargo-target entries before deletion."
          | onix.PositiveInteger
          | default
          = 72,
        disk_gc_min_free_gib
          | doc "Free-space pressure threshold in GiB for kiln disk-gc."
          | std.number.Nat
          | default
          = 20,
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
      let host_name = args.machine_name in
      let worktree_parent =
        let parts = std.string.split "/" cfg.worktree_root in
        let parent_parts = std.array.slice 0 (std.array.length parts - 1) parts in
        let joined = std.string.join "/" parent_parts in
        if joined == "" then "/" else joined
      in
      let cargo_target_root = "%{cfg.home}/.cargo-target" in
      let required_units_nu =
        cfg.required_units
        |> std.array.map nu_quote
        |> std.string.join ", "
      in
      let status_reporter_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Report observed OnixOS generation, system path, and required unit health
          # to the Kiln Fleet coordinator inside its 120s status freshness bound.
          let host = %{nu_quote host_name}
          let api = %{nu_quote cfg.coordinator_url}
          let required_units = [%{required_units_nu}]

          let system_path = (^%{p.coreutils}/bin/readlink -f /run/current-system | str trim)
          let now_ms = ((^%{p.coreutils}/bin/date +%s%3N | str trim) | into int)

          let host_meta = (
            try { open /run/current-system/onixos-host.json } catch { {} }
          )
          let meta_rev = ($host_meta | get -o configuration_revision | default "" | str trim)
          let receipt = (
            try { open /var/lib/kiln-fleet/deployed-rev.json } catch { {} }
          )
          let receipt_sys = ($receipt | get -o system_path | default "" | str trim)
          let receipt_rev = if ($receipt_sys == $system_path) {
            $receipt | get -o configuration_revision | default "" | str trim
          } else {
            ""
          }
          let raw_rev = if ($meta_rev | is-not-empty) { $meta_rev } else { $receipt_rev }
          let observed_rev = ($raw_rev | str replace --regex "-dirty$" "")

          let iroh_key_file = (
            let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
            if ($cred_dir | is-not-empty) and (($cred_dir | path join "iroh-key") | path exists) {
              $cred_dir | path join "iroh-key"
            } else {
              %{nu_quote cfg.iroh_key_file}
            }
          )

          let drift_raw = (
            try {
              with-env { KILN_FLEET_IROH_KEY_FILE: $iroh_key_file } {
                ^%{p."kiln-fleet"}/bin/kiln-fleet drift --server $api
              }
            } catch {
              "{}"
            }
          )
          let drift = (try { $drift_raw | from json } catch { {} })
          let machine_spec = ($drift | get -o machines | default {} | get -o $host | default {} | get -o spec | default {})
          let target_rev = ($machine_spec | get -o target_rev | default "" | str trim)
          let spec_gen = ($machine_spec | get -o spec_generation | default 0 | into int)

          let onixos_link = (try { ^%{p.coreutils}/bin/readlink /nix/var/onixos/profiles/system | str trim } catch { "" })
          let profile_link = (
            if ($onixos_link | is-not-empty) {
              $onixos_link
            } else {
              try { ^%{p.coreutils}/bin/readlink /nix/var/nix/profiles/system | str trim } catch { "" }
            }
          )

          let observed_gen = (
            if ($observed_rev | is-not-empty) and ($target_rev | is-not-empty) and ($observed_rev == $target_rev) {
              $spec_gen
            } else {
              let matched = ($profile_link | parse --regex "^system-(?<gen>[0-9]+)-link$")
              if ($matched | is-not-empty) {
                $matched | get 0.gen | into int
              } else {
                0
              }
            }
          )

          let unhealthy = (
            $required_units | where {|unit|
              let res = (^%{p.systemd}/bin/systemctl is-active --quiet $unit | complete)
              $res.exit_code != 0
            }
          )

          let ready_status = if ($unhealthy | is-empty) { "true" } else { "false" }
          let ready_reason = if ($unhealthy | is-empty) { "host units active" } else { $"inactive units: ($unhealthy | str join ' ')" }
          let smoke_status = if ($unhealthy | is-empty) { "true" } else { "false" }
          let smoke_reason = if ($unhealthy | is-empty) { "host services active" } else { $"inactive units: ($unhealthy | str join ' ')" }

          let base_conditions = [
            { kind: "ready", status: $ready_status, observed_generation: $observed_gen, reason: $ready_reason, updated_ms: $now_ms },
            { kind: "smoke_passed", status: $smoke_status, observed_generation: $observed_gen, reason: $smoke_reason, updated_ms: $now_ms },
          ]
          let conditions = if ($unhealthy | is-empty) {
            $base_conditions
          } else {
            $base_conditions | append {
              kind: "degraded",
              status: "true",
              observed_generation: $observed_gen,
              reason: $ready_reason,
              updated_ms: $now_ms,
            }
          }

          let payload = ({
            observed_rev: (if ($observed_rev | is-empty) { null } else { $observed_rev }),
            observed_generation: $observed_gen,
            system_path: $system_path,
            conditions: $conditions,
          } | to json -r)

          with-env { KILN_FLEET_IROH_KEY_FILE: $iroh_key_file } {
            $payload | ^%{p."kiln-fleet"}/bin/kiln-fleet report-status --machine $host --server $api | ignore
          }
        "%
      in
      let upload_pack_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Forced-command guard for Kiln's coordinator SSH key: permit only
          # git-upload-pack against repositories beneath the Kiln worktree root.
          let request = ($env.SSH_ORIGINAL_COMMAND? | default "")
          let prefix = "git-upload-pack '"
          if not ($request | str starts-with $prefix) or not ($request | str ends-with "'") {
            print -e "kiln-fleet: only git-upload-pack is allowed"
            exit 1
          }
          let path = ($request | str substring 17..-2)
          if ($path | str contains "..") or ($path | str contains "'") {
            print -e "kiln-fleet: refused path"
            exit 1
          }
          if not ($path | str starts-with %{nu_quote "%{cfg.worktree_root}/"}) {
            print -e "kiln-fleet: only Kiln worktrees can be fetched"
            exit 1
          }
          exec %{p.git}/bin/git-upload-pack $path
        "%
      in
      let disk_gc_exec =
        [
          "%{p.kiln}/bin/kiln",
          "disk-gc",
          "--apply",
          "--json",
          "--max-age-hours",
          std.to_string cfg.disk_gc_max_age_hours,
          "--cargo-target-max-age-hours",
          std.to_string cfg.disk_gc_cargo_target_max_age_hours,
          "--min-free-gib",
          std.to_string cfg.disk_gc_min_free_gib,
          "--tmp-root",
          "/tmp",
          "--cargo-target-root",
          shell_arg cargo_target_root,
        ]
        |> std.string.join " "
      in
      let is_socket_mode = cfg.credentials_mode == 'socket in
      let iroh_cred_directive =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "iroh-key" cfg.iroh_key_file).directive
      in
      let status_reporter_ordering =
        credentials.socket_unit_ordering
          cfg.credentials_mode
          [
            "network-online.target",
            "herdr-%{cfg.herdr_session}.service",
            "mantle-rust-cache.service",
            "mantle-cas-http.service",
          ]
          "network-online.target"
      in
      let status_reporter_env =
        if is_socket_mode then
          "KILN_FLEET_IROH_KEY_FILE=%d/iroh-key"
        else
          "KILN_FLEET_IROH_KEY_FILE=%{cfg.iroh_key_file}"
      in
      let herdr_env =
        [
          "HOME=%{cfg.home}",
          "SHELL=%{cfg.login_shell}",
          "XDG_RUNTIME_DIR=/run/user/%{std.to_string cfg.uid}",
          "PATH=/etc/profiles/per-user/%{cfg.user}/bin:/run/current-system/sw/bin",
          "KILN_FLEET_SERVER=%{cfg.coordinator_url}",
        ]
        @ (
          if is_socket_mode && credentials.is_artifact_path cfg.iroh_key_file then
            []
          else
            ["KILN_FLEET_IROH_KEY_FILE=%{cfg.iroh_key_file}"]
        )
      in
      {
        output =
          {
            host = {
              packages = [p."kiln-fleet", p."kiln-branchfs-fuse", p.omp, p.nushell],
              environment = {
                KILN_FLEET_SERVER = cfg.coordinator_url,
                KILN_FLEET_IROH_KEY_FILE = cfg.iroh_key_file,
              },
              tmpfiles =
                (if cfg.manage_state_dir then ["d /var/lib/kiln-fleet 0755 root root -"] else [])
                @ [
                  "d %{worktree_parent} 0700 %{cfg.user} %{cfg.group} -",
                  "d %{cfg.worktree_root} 0700 %{cfg.user} %{cfg.group} -",
                ],
              files = {
                "kiln/status-reporter.nu" = {
                  text = status_reporter_script,
                  mode = "0755",
                },
                "kiln/upload-pack.nu" = {
                  text = upload_pack_script,
                  mode = "0755",
                },
                "fish/conf.d/onixos-kiln-fleet.fish".text = m%"
                  # Fish does not read /etc/profile; export Kiln Fleet coordinator endpoint.
                  set -gx KILN_FLEET_SERVER %{shell_arg cfg.coordinator_url}
                  set -gx KILN_FLEET_IROH_KEY_FILE %{shell_arg cfg.iroh_key_file}
                "%,
              },
              units = {
                "herdr-%{cfg.herdr_session}.service" = {
                  sections = {
                    Unit = {
                      Description = "Headless herdr session for Kiln-dispatched agents",
                      After = "network-online.target",
                      Wants = "network-online.target",
                    },
                    Service = {
                      User = cfg.user,
                      Group = cfg.group,
                      # A restart stops every pane, so switching generations must not kill
                      # dispatched agents; restart manually after a herdr upgrade.
                      X-RestartIfChanged = "false",
                      Environment = herdr_env,
                      ExecStart = "%{p.herdr}/bin/herdr --session %{shell_arg cfg.herdr_session} server",
                      ExecStop = "%{p.herdr}/bin/herdr --session %{shell_arg cfg.herdr_session} server stop",
                      Restart = "on-failure",
                      RestartSec = "5",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
                "kiln-fleet-status-reporter.service" = {
                  sections = {
                    Unit =
                      {
                        Description = "Report observed host generation and health to Kiln Fleet",
                      }
                      & status_reporter_ordering,
                    Service = {
                      Type = "oneshot",
                      User = cfg.user,
                      Group = cfg.group,
                      LoadCredential = [iroh_cred_directive],
                      Environment = status_reporter_env,
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln/status-reporter.nu",
                    },
                  },
                },
                "kiln-fleet-status-reporter.timer" = {
                  sections = {
                    Unit = {
                      Description = "Periodic host status heartbeat to Kiln Fleet",
                    },
                    Timer = {
                      OnBootSec = "30s",
                      OnUnitActiveSec = "60s",
                      AccuracySec = "5s",
                    },
                  },
                  wanted_by = ["timers.target"],
                },
                "kiln-disk-gc.service" = {
                  sections = {
                    Unit = {
                      Description = "Kiln stale scratch Cargo target garbage collector",
                    },
                    Service = {
                      Type = "oneshot",
                      User = cfg.user,
                      Group = cfg.group,
                      Environment = "PATH=%{p.kiln}/bin:%{p.git}/bin",
                      ExecStart = disk_gc_exec,
                      Nice = "19",
                      IOSchedulingClass = "idle",
                      CPUSchedulingPolicy = "idle",
                      PrivateTmp = "false",
                      NoNewPrivileges = "true",
                      ProtectSystem = "strict",
                      ProtectHome = "false",
                      ReadWritePaths = ["-/tmp", "-%{cargo_target_root}"],
                      ProtectKernelTunables = "true",
                      ProtectKernelModules = "true",
                      ProtectControlGroups = "true",
                      RestrictSUIDSGID = "true",
                      LockPersonality = "true",
                      TimeoutStartSec = "30min",
                    },
                  },
                },
                "kiln-disk-gc.timer" = {
                  sections = {
                    Unit = {
                      Description = "Run the Kiln disk garbage collector",
                    },
                    Timer = {
                      OnCalendar = cfg.disk_gc_calendar,
                      Persistent = "true",
                      RandomizedDelaySec = "5min",
                    },
                  },
                  wanted_by = ["timers.target"],
                },
              },
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix [{ path = cfg.iroh_key_file, secret = true }],
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "kiln-fleet-agent",
              role_name = 'host,
              instance_name = "kiln-fleet-agent",
              machine_name = "aspen2",
              settings = defaults,
              packages = {
                coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
                curl = "/nix/store/00000000000000000000000000000000-curl",
                git = "/nix/store/00000000000000000000000000000000-git",
                herdr = "/nix/store/00000000000000000000000000000000-herdr",
                kiln = "/nix/store/00000000000000000000000000000000-kiln",
                "kiln-branchfs-fuse" = "/nix/store/00000000000000000000000000000000-kiln-branchfs-fuse",
                "kiln-fleet" = "/nix/store/00000000000000000000000000000000-kiln-fleet",
                nushell = "/nix/store/00000000000000000000000000000000-nushell",
                omp = "/nix/store/00000000000000000000000000000000-omp",
                systemd = "/nix/store/00000000000000000000000000000000-systemd",
              },
            }
          )
        ).output
      in
      let sample = sample_out.host in
      [
        credentials.assert_no_dangling_credentials sample_out,
        sample.packages
        == [
          "/nix/store/00000000000000000000000000000000-kiln-fleet",
          "/nix/store/00000000000000000000000000000000-kiln-branchfs-fuse",
          "/nix/store/00000000000000000000000000000000-omp",
          "/nix/store/00000000000000000000000000000000-nushell",
        ],
        sample.environment.KILN_FLEET_SERVER == "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:9421",
        sample.environment.KILN_FLEET_IROH_KEY_FILE == "/var/lib/kiln-fleet/iroh-secret.key",
        sample.tmpfiles
        == [
          "d /var/lib/kiln-fleet 0755 root root -",
          "d /home/brittonr/.local/state/kiln-fleet 0700 brittonr brittonr -",
          "d /home/brittonr/.local/state/kiln-fleet/worktrees 0700 brittonr brittonr -",
        ],
        sample.units."herdr-kiln.service".sections.Service.User == "brittonr",
        sample.units."herdr-kiln.service".sections.Service."X-RestartIfChanged" == "false",
        std.string.contains "--session kiln server" sample.units."herdr-kiln.service".sections.Service.ExecStart,
        sample.units."herdr-kiln.service".wanted_by == ["multi-user.target"],
        std.string.contains "/nix/var/onixos/profiles/system" sample.files."kiln/status-reporter.nu".text,
        std.string.contains "open /run/current-system/onixos-host.json" sample.files."kiln/status-reporter.nu".text,
        std.string.contains "get -o configuration_revision" sample.files."kiln/status-reporter.nu".text,
        std.string.contains "if ($meta_rev | is-not-empty) { $meta_rev }" sample.files."kiln/status-reporter.nu".text,
        std.string.contains "let host = \"aspen2\"" sample.files."kiln/status-reporter.nu".text,
        std.string.contains "mantle-cas-http.service" sample.files."kiln/status-reporter.nu".text,
        sample.units."kiln-fleet-status-reporter.service".sections.Service.User == "brittonr",
        sample.units."kiln-fleet-status-reporter.service".sections.Service.LoadCredential
        == ["iroh-key:/var/lib/kiln-fleet/iroh-secret.key"],
        std.string.contains "CREDENTIALS_DIRECTORY" sample.files."kiln/status-reporter.nu".text,
        !(
          std.array.elem
            "d /var/lib/kiln-fleet 0755 root root -"
            (
              impl (
                onix.testing.mock_args {
                  service = "kiln-fleet-agent",
                  role_name = 'host,
                  instance_name = "kiln-fleet-agent",
                  machine_name = "aspen1",
                  settings = defaults & { manage_state_dir | force = false },
                  packages = {
                    coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
                    curl = "/nix/store/00000000000000000000000000000000-curl",
                    git = "/nix/store/00000000000000000000000000000000-git",
                    herdr = "/nix/store/00000000000000000000000000000000-herdr",
                    kiln = "/nix/store/00000000000000000000000000000000-kiln",
                    "kiln-branchfs-fuse" = "/nix/store/00000000000000000000000000000000-kiln-branchfs-fuse",
                    "kiln-fleet" = "/nix/store/00000000000000000000000000000000-kiln-fleet",
                    nushell = "/nix/store/00000000000000000000000000000000-nushell",
                    omp = "/nix/store/00000000000000000000000000000000-omp",
                    systemd = "/nix/store/00000000000000000000000000000000-systemd",
                  },
                }
              )
            ).output.host.tmpfiles
        ),
        sample.units."kiln-fleet-status-reporter.timer".wanted_by == ["timers.target"],
        sample.units."kiln-fleet-status-reporter.timer".sections.Timer.OnUnitActiveSec == "60s",
        std.string.contains "/home/brittonr/.local/state/kiln-fleet/worktrees/" sample.files."kiln/upload-pack.nu".text,
        std.string.contains "disk-gc --apply --json" sample.units."kiln-disk-gc.service".sections.Service.ExecStart,
        sample.units."kiln-disk-gc.timer".wanted_by == ["timers.target"],
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
