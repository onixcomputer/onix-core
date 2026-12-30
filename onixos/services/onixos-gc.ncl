# Native OnixOS store garbage collection and ENOSPC disk-headroom guard.
#
# Prevents two catastrophic failure modes on pure-OnixOS hosts:
#   1. Legacy `nix-store --gc` does not know about OnixOS closures (which are
#      not registered in `/nix/var/nix/db/db.sqlite`) and will delete live
#      `/run/current-system` binaries such as `bash`/`fish`. This module masks
#      `nix-gc.timer` and `nix-gc.service` to `/dev/null` statically via
#      `files."systemd/system/nix-gc.{timer,service}".link = "/dev/null"`
#      (never via `tmpfiles` `L+`, since `/etc/systemd/system` is a symlink
#      into the read-only `/nix/store` generation tree).
#   2. Unbounded store / journal growth filling `/` or `/nix/store` to 100%
#      (ENOSPC). This module schedules native `onix gc` via `onixos-gc.timer`
#      and continuously enforces a free-space floor / max-utilization ceiling
#      via `onixos-disk-guard.timer` (every 15 minutes by default).
#
# Zero `nix`/`nix-store` packages, zero Clan vars, pure Nickel + Nushell.
fun onix =>
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let default_fleet_tcb_manifest_blake3 =
    "611e7831d72e8be615d37b921f78b26283e150e416b40ed6dd673e5028e7fe69"
  in
  let is_under_onixos_var = fun path =>
    path == "/nix/var/onixos" || std.string.is_match "^/nix/var/onixos/" path
  in
  let is_valid_onix_bin = fun v =>
    std.is_string v
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(disk_headroom.has_path_traversal v)
    && std.string.is_match "^/(nix|mantle)/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+/bin/onix$" v
  in
  let is_valid_vacuum_size = fun v =>
    std.is_string v && std.string.is_match "^[1-9][0-9]*[KMGT]$" v
  in
  let OnixBin =
    std.contract.custom (fun label value =>
      if is_valid_onix_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid onix_bin '%{std.to_string value}': expected /nix/store/<32-char-hash>-<name>/bin/onix"
        |> std.contract.blame
    )
  in
  let JournalVacuumSize =
    std.contract.custom (fun label value =>
      if is_valid_vacuum_size value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid journal_vacuum_size '%{std.to_string value}': expected positive size like 200M or 1G"
        |> std.contract.blame
    )
  in
  let _validate_settings_impl = fun cfg =>
    let has_onix_bin = std.record.has_field "onix_bin" cfg in
    let has_mantle_state = std.record.has_field "mantle_state_dir" cfg in
    let has_mantle_store = std.record.has_field "mantle_store_dir" cfg in
    let has_aspen_state = std.record.has_field "aspen_coord_state_root" cfg in
    let is_valid_persistent_state_dir = fun v =>
      disk_headroom.is_safe_absolute_path v
      && disk_headroom.parent_dir v != "/"
      && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
      && !(v == "/tmp" || std.string.is_match "^/tmp/" v)
      && !(v == "/var/tmp" || std.string.is_match "^/var/tmp/" v)
      && !(v == "/run" || std.string.is_match "^/run/" v)
    in
    if has_onix_bin && disk_headroom.has_path_traversal cfg.onix_bin then
      'Error { message = "onixos-gc: onix_bin rejects path traversal '..'" }
    else if has_onix_bin && !(is_valid_onix_bin cfg.onix_bin) then
      'Error { message = "onixos-gc: invalid onix_bin '%{std.to_string cfg.onix_bin}' (expected /nix/store/<32-char-hash>-<name>/bin/onix)" }
    else if !(disk_headroom.is_valid_schedule cfg.schedule) then
      'Error { message = "onixos-gc: schedule must be a valid single-line systemd calendar expression without backslashes or control characters" }
    else if !(disk_headroom.is_valid_schedule cfg.disk_guard_interval) then
      'Error { message = "onixos-gc: disk_guard_interval must be a valid single-line systemd calendar expression without backslashes or control characters" }
    else if !(disk_headroom.is_positive_int cfg.keep_generations) then
      'Error { message = "onixos-gc: keep_generations must be a positive integer (>= 1)" }
    else if !(disk_headroom.is_positive_int cfg.min_free_gb) then
      'Error { message = "onixos-gc: min_free_gb must be a positive integer (>= 1)" }
    else if !(disk_headroom.is_valid_disk_used_pct_in 50 95 cfg.max_disk_used_pct) then
      'Error { message = "onixos-gc: max_disk_used_pct must be an integer in 50..=95" }
    else if !(is_valid_vacuum_size cfg.journal_vacuum_size) then
      'Error { message = "onixos-gc: journal_vacuum_size must match ^[1-9][0-9]*[KMGT]$" }
    else if !(disk_headroom.is_safe_absolute_path cfg.store_dir) then
      'Error { message = "onixos-gc: store_dir must be a safe non-root absolute path without '..' or metacharacters" }
    else if !(disk_headroom.is_safe_absolute_path cfg.gc_roots_dir) then
      'Error { message = "onixos-gc: gc_roots_dir must be a safe non-root absolute path without '..' or metacharacters" }
    else if std.record.has_field "profiles_dir" cfg && !(disk_headroom.is_safe_absolute_path cfg.profiles_dir) then
      'Error { message = "onixos-gc: profiles_dir must be a safe non-root absolute path without '..' or metacharacters" }
    else if !(disk_headroom.is_safe_absolute_path cfg.lock_file) then
      'Error { message = "onixos-gc: lock_file must be a safe non-root absolute path without '..' or metacharacters" }
    else if disk_headroom.parent_dir cfg.lock_file == "/" then
      'Error { message = "onixos-gc: lock_file must live inside a non-root parent directory (cannot be directly under '/')" }
    else if has_mantle_state && !(is_valid_persistent_state_dir cfg.mantle_state_dir) then
      'Error { message = "onixos-gc: mantle_state_dir must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run" }
    else if has_mantle_store && !(is_valid_persistent_state_dir cfg.mantle_store_dir) then
      'Error { message = "onixos-gc: mantle_store_dir must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run" }
    else if has_aspen_state && !(is_valid_persistent_state_dir cfg.aspen_coord_state_root) then
      'Error { message = "onixos-gc: aspen_coord_state_root must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run" }
    else if std.record.has_field "fleet_tcb_manifest_blake3" cfg && !(fleet.is_lower_hex64 cfg.fleet_tcb_manifest_blake3) then
      'Error { message = "onixos-gc: fleet_tcb_manifest_blake3 must be a 64-lowercase-hex BLAKE3 digest" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/onixos-gc",
        description = "Native OnixOS store garbage collection (onix gc + optional Aspen lease-gated mantle store gc), periodic ENOSPC disk-headroom guard, journal vacuum, and hard masking of legacy nix-gc units.",
        categories = ["onixos", "maintenance", "storage"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd timers/services, tmpfiles, and /etc/onix/gc-policy.json for native store GC and ENOSPC protection.",
          },
        ],
      },
      packages = [
        "coreutils",
        "mantle-bin",
        "molten",
        "nushell",
        "onix",
        "systemd",
      ],
      roles.host =
        {
          onix_bin
            | doc "Optional explicit /nix/store/<hash>-<name>/bin/onix path; defaults to the resolved onix package binary."
            | OnixBin
            | optional,
          schedule
            | doc "Systemd OnCalendar schedule for periodic native OnixOS store GC."
            | disk_headroom.SystemdCalendar
            | default
            = "daily",
          disk_guard_interval
            | doc "Systemd OnCalendar schedule for the ENOSPC disk headroom guard (default: every 15 minutes)."
            | disk_headroom.SystemdCalendar
            | default
            = "*:0/15",
          keep_generations
            | doc "Minimum number of recent OnixOS generations retained by native onix gc."
            | onix.PositiveInteger
            | default
            = 3,
          min_free_gb
            | doc "Minimum free GiB floor enforced by onixos-disk-guard on / and store_dir."
            | onix.PositiveInteger
            | default
            = 20,
          max_disk_used_pct
            | doc "Maximum allowed disk utilization percentage (50..=95) before onixos-disk-guard triggers vacuum + native onix gc."
            | (disk_headroom.DiskUsedPct "max_disk_used_pct" 50 95)
            | default
            = 85,
          journal_vacuum_size
            | doc "Maximum systemd journal disk usage retained by journalctl --vacuum-size."
            | JournalVacuumSize
            | default
            = "200M",
          store_dir
            | doc "OnixOS store directory guarded for disk headroom and garbage collection."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/nix/store",
          gc_roots_dir
            | doc "Directory holding OnixOS GC root symlinks."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/nix/var/onixos/gcroots",
          profiles_dir
            | doc "Directory holding OnixOS numbered system profile links retained by --keep-generations."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/nix/var/onixos/profiles",
          lock_file
            | doc "Exclusive flock file coordinating native onix gc with onix-onixos-deploy.sh (must reside in a non-root parent directory)."
            | disk_headroom.LockFilePath
            | default
            = "/nix/var/onixos/gc.lock",
          mantle_gc_enable
            | doc "Run native `mantle store gc` on mantle_state_dir during scheduled GC (fail-closed when aspen_lease_gate_enable is true)."
            | Bool
            | default
            = true,
          mantle_state_dir
            | doc "Canonical shared Mantle CA-store state directory guarded by mantle store gc."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/var/lib/kiln-mantle/state",
          mantle_store_dir
            | doc "Canonical shared Mantle store directory passed to `mantle --store` and `molten mantle-coord gc-plan-check --store-dir`."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/var/lib/kiln-mantle/store",
          aspen_lease_gate_enable
            | doc "Gate `mantle store gc --execute` behind `molten mantle-coord gc-plan-check --claim` so GC cannot evict active fleet build roots."
            | Bool
            | default
            = true,
          aspen_coord_state_root
            | doc "Persistent Molten Aspen coordinator state root passed to `molten mantle-coord gc-plan-check --state-root` (must be writable for `.coord.lock`, `gc-fences/`, and `gc-receipts/`)."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/var/lib/molten-fabric",
          fleet_tcb_manifest_blake3
            | doc "Pinned 64-lowercase-hex BLAKE3 digest of fleet-tcb-pins.json passed to onixos-gc/onixos-disk-guard via ONIX_FLEET_TCB_MANIFEST_BLAKE3."
            | fleet.LowerHex64
            | default
            = default_fleet_tcb_manifest_blake3,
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
      let onix_bin_path =
        if std.record.has_field "onix_bin" cfg then
          cfg.onix_bin
        else
          "%{p.onix}/bin/onix"
      in
      let mantle_bin_path = "%{p."mantle-bin"}/bin/mantle" in
      let molten_bin_path = "%{p.molten}/bin/molten" in
      let min_free_mb_val = cfg.min_free_gb * 1024 in
      let gc_policy_json =
        std.serialize 'Json {
          schema = "onix.gc-policy.v1",
          onix_bin = onix_bin_path,
          schedule = cfg.schedule,
          disk_guard_interval = cfg.disk_guard_interval,
          keep_generations = cfg.keep_generations,
          min_free_gb = cfg.min_free_gb,
          min_free_mb = min_free_mb_val,
          max_disk_used_pct = cfg.max_disk_used_pct,
          journal_vacuum_size = cfg.journal_vacuum_size,
          store_dir = cfg.store_dir,
          gc_roots_dir = cfg.gc_roots_dir,
          profiles_dir = cfg.profiles_dir,
          gc_lock_file = cfg.lock_file,
          mantle_gc_enable = cfg.mantle_gc_enable,
          mantle_state_dir = cfg.mantle_state_dir,
          mantle_store_dir = cfg.mantle_store_dir,
          aspen_lease_gate_enable = cfg.aspen_lease_gate_enable,
          aspen_coord_state_root = cfg.aspen_coord_state_root,
          legacy_nix_gc_forbidden = true,
        }
      in
      let aspen_gate_nu_snippet =
        if cfg.aspen_lease_gate_enable then
          m%"
            let now_ms = (((date now | into int) / 1_000_000) | into int)
            mut evict_args = []
            for p in $evict_paths {
              $evict_args = ($evict_args | append ["--evict", $p])
            }
            let gate = (^%{molten_bin_path} mantle-coord gc-plan-check --state-root $aspen_state_root --host %{host_name} --plan-digest $plan_id --store-dir $mantle_store_dir --now-ms $now_ms --claim --json ...$evict_args | complete)
            if $gate.exit_code != 0 {
              let gate_doc = (try { $gate.stdout | from json } catch { {} })
              let decision = ($gate_doc | get -o decision | default "")
              if $decision == "Deny" or ($gate.stdout | str contains "Deny") {
                print -e $"onixos-mantle-gc: Aspen lease gate denied plan ($plan_id) to protect active fleet build roots; skipping execute. stderr=($gate.stderr)"
              } else {
                print -e $"onixos-mantle-gc: Aspen lease gate invocation failed \(exit ($gate.exit_code)\) for plan ($plan_id); failing closed without executing GC. stderr=($gate.stderr)"
              }
              exit 0
            }
          "%
        else
          ""
      in
      let mantle_gc_nu = m%"
        #!%{p.nushell}/bin/nu
        # Lease-gated native Mantle store garbage collector managed by onix-core/onixos-gc.
        let mantle_state_dir = %{disk_headroom.nu_quote cfg.mantle_state_dir}
        let mantle_store_dir = %{disk_headroom.nu_quote cfg.mantle_store_dir}
        let aspen_state_root = %{disk_headroom.nu_quote cfg.aspen_coord_state_root}

        if not ($mantle_state_dir | path exists) {
          print $"onixos-mantle-gc: state dir ($mantle_state_dir) not present yet; skipping"
          exit 0
        }

        let plan_res = (^%{mantle_bin_path} --state-dir $mantle_state_dir --store $mantle_store_dir store gc --json | complete)
        if $plan_res.exit_code != 0 {
          print -e $"onixos-mantle-gc: failed to plan mantle store gc: ($plan_res.stderr)"
          exit $plan_res.exit_code
        }
        let plan_doc = (try { $plan_res.stdout | from json } catch { {} })
        let plan_id = ($plan_doc | get -o plan_id | default "")
        let evict_paths = ($plan_doc | get -o candidate_paths | default [])
        if ($plan_id | is-empty) or ($evict_paths | is-empty) {
          print "onixos-mantle-gc: no reclaimable Mantle store paths planned"
          exit 0
        }
        %{aspen_gate_nu_snippet}
        ^%{mantle_bin_path} --state-dir $mantle_state_dir --store $mantle_store_dir store gc --execute --plan-id $plan_id --json
        exit $env.LAST_EXIT_CODE
      "% in
      let disk_guard_nu = m%"
        #!%{p.nushell}/bin/nu
        let store_dir = %{disk_headroom.nu_quote cfg.store_dir}
        let gc_roots_dir = %{disk_headroom.nu_quote cfg.gc_roots_dir}
        let profiles_dir = %{disk_headroom.nu_quote cfg.profiles_dir}
        let lock_file = %{disk_headroom.nu_quote cfg.lock_file}
        let min_free_gb = %{std.to_string cfg.min_free_gb}
        let max_used_pct = %{std.to_string cfg.max_disk_used_pct}
        let keep_generations = %{std.to_string cfg.keep_generations}

        %{disk_headroom.nu_check_df_headroom_fn p.coreutils}

        let reasons = (check_df_headroom "onixos-disk-guard" $min_free_gb $max_used_pct ["/" $store_dir])
        if ($reasons | is-not-empty) {
          print -e $"onixos-disk-guard: threshold breached \(($reasons | str join '; ')\); vacuuming journal and running native onix gc"
          ^%{p.systemd}/bin/journalctl --vacuum-size=%{cfg.journal_vacuum_size} | complete | ignore
          ^%{onix_bin_path} gc --store-dir $store_dir --onixos-gcroots-dir $gc_roots_dir --profiles-dir $profiles_dir --lock-file $lock_file --keep-generations $keep_generations --json
        }
      "% in
      let lock_dir = disk_headroom.parent_dir cfg.lock_file in
      let tmpfiles_list =
        ["d /nix/var/onixos 0755 root root -"]
        @ (if lock_dir != "/nix/var/onixos" && lock_dir != cfg.gc_roots_dir then ["d %{lock_dir} 0755 root root -"] else [])
        @ (if cfg.gc_roots_dir != "/nix/var/onixos" then ["d %{cfg.gc_roots_dir} 0755 root root -"] else [])
      in
      let rw_paths =
        [cfg.store_dir, "/nix/var/onixos"]
        @ (if !(is_under_onixos_var lock_dir) && lock_dir != cfg.store_dir then [lock_dir] else [])
        @ (if !(is_under_onixos_var cfg.gc_roots_dir) && cfg.gc_roots_dir != lock_dir && cfg.gc_roots_dir != cfg.store_dir then [cfg.gc_roots_dir] else [])
        @ (if cfg.mantle_gc_enable then ["-%{cfg.mantle_state_dir}", "-%{cfg.mantle_store_dir}"] else [])
        @ (if cfg.mantle_gc_enable && cfg.aspen_lease_gate_enable then ["-%{cfg.aspen_coord_state_root}"] else [])
        @ ["-/var/log/journal"]
      in
      let mantle_gc_files =
        if cfg.mantle_gc_enable then
          {
            "onix/bin/onixos-mantle-gc.nu" = {
              text = mantle_gc_nu,
              mode = "0755",
            },
          }
        else
          {}
      in
      let gc_exec_start =
        [
          "-%{p.systemd}/bin/journalctl --vacuum-size=%{cfg.journal_vacuum_size}",
          "%{onix_bin_path} gc --store-dir %{cfg.store_dir} --onixos-gcroots-dir %{cfg.gc_roots_dir} --profiles-dir %{cfg.profiles_dir} --lock-file %{cfg.lock_file} --keep-generations %{std.to_string cfg.keep_generations} --json",
        ]
        @ (
          if cfg.mantle_gc_enable then
            ["%{p.nushell}/bin/nu --no-config-file /etc/onix/bin/onixos-mantle-gc.nu"]
          else
            []
        )
      in
      std.seq _validated {
        output.host = {
          packages = [p.onix],
          tmpfiles = tmpfiles_list,
          files =
            {
              "onix/gc-policy.json".text = gc_policy_json,
              "onix/bin/onixos-disk-guard.nu" = {
                text = disk_guard_nu,
                mode = "0755",
              },
              "systemd/system/nix-gc.timer".link = "/dev/null",
              "systemd/system/nix-gc.service".link = "/dev/null",
            }
            & mantle_gc_files,
          units = {
            "onixos-gc.service" = {
              sections = {
                Unit = {
                  Description = "Native OnixOS store garbage collection and journal vacuum",
                  ConditionPathExists = "!/etc/initrd-release",
                },
                Service = {
                  Type = "oneshot",
                  Environment = [
                    "ONIX_MANTLE_STATE_DIR=%{cfg.mantle_state_dir}",
                    "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{cfg.fleet_tcb_manifest_blake3}",
                  ],
                  ExecStart = gc_exec_start,
                  Nice = "19",
                  IOSchedulingClass = "idle",
                  CPUSchedulingPolicy = "idle",
                  TimeoutStartSec = "30min",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectKernelTunables = "true",
                  ProtectKernelModules = "true",
                  ProtectControlGroups = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = rw_paths,
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                },
              },
            },
            "onixos-gc.timer" = {
              sections = {
                Unit = {
                  Description = "Scheduled native OnixOS store garbage collection",
                  ConditionPathExists = "!/etc/initrd-release",
                },
                Timer = {
                  OnCalendar = cfg.schedule,
                  Persistent = "true",
                  RandomizedDelaySec = "15min",
                  Unit = "onixos-gc.service",
                },
              },
              wanted_by = ["timers.target"],
            },
            "onixos-disk-guard.service" = {
              sections = {
                Unit = {
                  Description = "OnixOS ENOSPC disk headroom guard (journal vacuum + native onix gc)",
                  ConditionPathExists = "!/etc/initrd-release",
                },
                Service = {
                  Type = "oneshot",
                  Environment = [
                    "ONIX_MANTLE_STATE_DIR=%{cfg.mantle_state_dir}",
                    "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{cfg.fleet_tcb_manifest_blake3}",
                  ],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/onix/bin/onixos-disk-guard.nu",
                  Nice = "19",
                  IOSchedulingClass = "idle",
                  CPUSchedulingPolicy = "idle",
                  TimeoutStartSec = "30min",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectKernelTunables = "true",
                  ProtectKernelModules = "true",
                  ProtectControlGroups = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = rw_paths,
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                },
              },
            },
            "onixos-disk-guard.timer" = {
              sections = {
                Unit = {
                  Description = "Periodic OnixOS ENOSPC disk headroom guard",
                  ConditionPathExists = "!/etc/initrd-release",
                },
                Timer = {
                  OnCalendar = cfg.disk_guard_interval,
                  AccuracySec = "1min",
                  Persistent = "true",
                  Unit = "onixos-disk-guard.service",
                },
              },
              wanted_by = ["timers.target"],
            },
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        "mantle-bin" = "/nix/store/00000000000000000000000000000000-mantle-bin",
        molten = "/nix/store/00000000000000000000000000000000-molten",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        onix = "/nix/store/00000000000000000000000000000000-onix",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "onixos-gc",
              role_name = 'host,
              instance_name = "onixos-gc",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let ungated = run { aspen_lease_gate_enable | force = false } in
      let no_mantle_gc = run { mantle_gc_enable | force = false } in
      let custom_onix_bin = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-onix-0.2.0/bin/onix" in
      let custom =
        run {
          onix_bin = custom_onix_bin,
          schedule | force = "*-*-* 03:30:00",
          disk_guard_interval | force = "*:0/10",
          keep_generations | force = 5,
          min_free_gb | force = 40,
          max_disk_used_pct | force = 80,
          journal_vacuum_size | force = "500M",
          store_dir | force = "/mnt/store",
          gc_roots_dir | force = "/var/lib/onixos/gcroots",
          lock_file | force = "/var/lib/onixos/gc.lock",
        }
      in
      let policy = std.deserialize 'Json sample.files."onix/gc-policy.json".text in
      let custom_policy = std.deserialize 'Json custom.files."onix/gc-policy.json".text in
      let gc_exec = sample.units."onixos-gc.service".sections.Service.ExecStart in
      let custom_gc_exec = custom.units."onixos-gc.service".sections.Service.ExecStart in
      let guard_exec = sample.units."onixos-disk-guard.service".sections.Service.ExecStart in
      let guard_script = sample.files."onix/bin/onixos-disk-guard.nu".text in
      let custom_guard_script = custom.files."onix/bin/onixos-disk-guard.nu".text in
      let mantle_gc_script = sample.files."onix/bin/onixos-mantle-gc.nu".text in
      let ungated_script = ungated.files."onix/bin/onixos-mantle-gc.nu".text in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # Defaults JSON-serializable and strictly zero-Nix package list
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        sample.packages == ["/nix/store/00000000000000000000000000000000-onix"],

        # Policy JSON schema & fields (including Mantle GC & Aspen lease gate)
        policy.schema == "onix.gc-policy.v1",
        policy.onix_bin == "/nix/store/00000000000000000000000000000000-onix/bin/onix",
        policy.schedule == "daily",
        policy.disk_guard_interval == "*:0/15",
        policy.keep_generations == 3,
        policy.min_free_gb == 20,
        policy.min_free_mb == 20480,
        policy.max_disk_used_pct == 85,
        policy.journal_vacuum_size == "200M",
        policy.store_dir == "/nix/store",
        policy.gc_roots_dir == "/nix/var/onixos/gcroots",
        policy.profiles_dir == "/nix/var/onixos/profiles",
        policy.gc_lock_file == "/nix/var/onixos/gc.lock",
        policy.mantle_gc_enable == true,
        policy.mantle_state_dir == "/var/lib/kiln-mantle/state",
        policy.mantle_store_dir == "/var/lib/kiln-mantle/store",
        policy.aspen_lease_gate_enable == true,
        policy.aspen_coord_state_root == "/var/lib/molten-fabric",
        policy.legacy_nix_gc_forbidden == true,
        custom_policy.onix_bin == custom_onix_bin,
        custom_policy.min_free_mb == 40960,
        custom_policy.keep_generations == 5,
        custom_policy.store_dir == "/mnt/store",
        custom_policy.gc_roots_dir == "/var/lib/onixos/gcroots",
        custom_policy.gc_lock_file == "/var/lib/onixos/gc.lock",

        # Mantle store GC + Aspen `molten mantle-coord gc-plan-check --claim` lease gating + TCB manifest pin
        std.array.elem "ONIX_MANTLE_STATE_DIR=/var/lib/kiln-mantle/state" sample.units."onixos-gc.service".sections.Service.Environment,
        std.array.elem "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{default_fleet_tcb_manifest_blake3}" sample.units."onixos-gc.service".sections.Service.Environment,
        std.array.elem "ONIX_FLEET_TCB_MANIFEST_BLAKE3=%{default_fleet_tcb_manifest_blake3}" sample.units."onixos-disk-guard.service".sections.Service.Environment,
        std.array.elem "-/var/lib/kiln-mantle/state" sample.units."onixos-gc.service".sections.Service.ReadWritePaths,
        std.array.elem "-/var/lib/kiln-mantle/store" sample.units."onixos-gc.service".sections.Service.ReadWritePaths,
        std.array.elem "-/var/lib/molten-fabric" sample.units."onixos-gc.service".sections.Service.ReadWritePaths,
        std.array.any (fun cmd => std.string.contains "/etc/onix/bin/onixos-mantle-gc.nu" cmd) gc_exec,
        std.string.contains "store gc --json" mantle_gc_script,
        std.string.contains "get -o candidate_paths" mantle_gc_script,
        std.string.contains "mantle-coord gc-plan-check --state-root $aspen_state_root --host aspen1 --plan-digest $plan_id --store-dir $mantle_store_dir --now-ms $now_ms --claim --json ...$evict_args" mantle_gc_script,
        std.string.contains "store gc --execute --plan-id $plan_id --json" mantle_gc_script,
        !(std.string.contains "mantle-coord gc-plan-check" ungated_script),
        std.string.contains "store gc --execute --plan-id $plan_id --json" ungated_script,
        !(std.record.has_field "onix/bin/onixos-mantle-gc.nu" no_mantle_gc.files),
        !(std.array.any (fun cmd => std.string.contains "onixos-mantle-gc.nu" cmd) no_mantle_gc.units."onixos-gc.service".sections.Service.ExecStart),

        # tmpfiles provisions /nix/var/onixos, custom lock_dir & gcroots ONLY (never writes L+ into read-only /etc/systemd/system)
        std.array.elem "d /nix/var/onixos 0755 root root -" sample.tmpfiles,
        std.array.elem "d /nix/var/onixos/gcroots 0755 root root -" sample.tmpfiles,
        std.array.elem "d /var/lib/onixos 0755 root root -" custom.tmpfiles,
        std.array.elem "d /var/lib/onixos/gcroots 0755 root root -" custom.tmpfiles,
        std.array.elem "/var/lib/onixos" custom.units."onixos-gc.service".sections.Service.ReadWritePaths,
        std.array.elem "/var/lib/onixos" custom.units."onixos-disk-guard.service".sections.Service.ReadWritePaths,
        !(std.array.elem "-/var/lib/onixos/gc.lock" custom.units."onixos-gc.service".sections.Service.ReadWritePaths),
        !(std.array.any (fun rule => std.string.contains "/etc/systemd/system/nix-gc" rule) sample.tmpfiles),
        sample.files."systemd/system/nix-gc.timer".link == "/dev/null",
        sample.files."systemd/system/nix-gc.service".link == "/dev/null",

        # Native onixos-gc.service & onixos-gc.timer forward explicit paths and never call nix-store
        sample.units."onixos-gc.service".sections.Service.Type == "oneshot",
        std.array.any (fun cmd => std.string.contains "journalctl --vacuum-size=200M" cmd) gc_exec,
        std.array.any (fun cmd => std.string.contains "/bin/onix gc --store-dir /nix/store --onixos-gcroots-dir /nix/var/onixos/gcroots --profiles-dir /nix/var/onixos/profiles --lock-file /nix/var/onixos/gc.lock --keep-generations 3 --json" cmd) gc_exec,
        std.array.any (fun cmd => std.string.contains "--store-dir /mnt/store --onixos-gcroots-dir /var/lib/onixos/gcroots --profiles-dir /nix/var/onixos/profiles --lock-file /var/lib/onixos/gc.lock --keep-generations 5 --json" cmd) custom_gc_exec,
        !(std.array.any (fun cmd => std.string.contains "nix-store" cmd) gc_exec),
        sample.units."onixos-gc.timer".wanted_by == ["timers.target"],
        sample.units."onixos-gc.timer".sections.Timer.OnCalendar == "daily",

        # Native onixos-disk-guard.service & onixos-disk-guard.timer (never calls nix-store, omits --min-free-mb)
        sample.units."onixos-disk-guard.service".sections.Service.Type == "oneshot",
        std.string.contains "/etc/onix/bin/onixos-disk-guard.nu" guard_exec,
        !(std.string.contains "nix-store" guard_exec),
        !(std.string.contains "nix-store" guard_script),
        !(std.string.contains "--min-free-mb" guard_script),
        std.string.contains "df -Pk -- ...$targets" guard_script,
        std.string.contains "check_df_headroom \"onixos-disk-guard\" $min_free_gb $max_used_pct [\"/\" $store_dir]" guard_script,
        std.string.contains "unparseable df -Pk row" guard_script,
        std.string.contains "journalctl --vacuum-size=200M" guard_script,
        std.string.contains "gc --store-dir $store_dir --onixos-gcroots-dir $gc_roots_dir --profiles-dir $profiles_dir --lock-file $lock_file --keep-generations $keep_generations --json" guard_script,
        std.string.contains "let min_free_gb = 20" guard_script,
        std.string.contains "let max_used_pct = 85" guard_script,
        std.string.contains custom_onix_bin custom_guard_script,
        std.string.contains "let store_dir = \"/mnt/store\"" custom_guard_script,
        std.string.contains "let gc_roots_dir = \"/var/lib/onixos/gcroots\"" custom_guard_script,
        std.string.contains "let lock_file = \"/var/lib/onixos/gc.lock\"" custom_guard_script,
        sample.units."onixos-disk-guard.timer".wanted_by == ["timers.target"],
        sample.units."onixos-disk-guard.timer".sections.Timer.OnCalendar == "*:0/15",
        custom.units."onixos-disk-guard.timer".sections.Timer.OnCalendar == "*:0/10",
        custom.units."onixos-gc.timer".sections.Timer.OnCalendar == "*-*-* 03:30:00",

        # Positive & negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_defaults),
        onix.testing.assert_ok (_validate_settings_impl (plain_defaults & { onix_bin = custom_onix_bin })),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { max_disk_used_pct | force = 49 }))
          "50..=95",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { max_disk_used_pct | force = 96 }))
          "50..=95",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { keep_generations | force = 0 }))
          "keep_generations must be a positive integer",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { min_free_gb | force = 0 }))
          "min_free_gb must be a positive integer",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { store_dir | force = "/nix/../etc" }))
          "store_dir must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { store_dir | force = "/nix/store;rm" }))
          "store_dir must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { gc_roots_dir | force = "relative/gcroots" }))
          "gc_roots_dir must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { gc_roots_dir | force = "/nix/var/$bad" }))
          "gc_roots_dir must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lock_file | force = "/nix/var/onixos/gc%s.lock" }))
          "lock_file must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lock_file | force = "/./gc.lock" }))
          "lock_file must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lock_file | force = "///gc.lock" }))
          "lock_file must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lock_file | force = "/nix/var/onixos//gc.lock" }))
          "lock_file must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lock_file | force = "/gc.lock" }))
          "non-root parent directory",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { onix_bin = "/nix/store/00000000000000000000000000000000-onix/../bin/onix" }))
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { onix_bin = "/usr/bin/onix" }))
          "invalid onix_bin",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { journal_vacuum_size | force = "0M" }))
          "journal_vacuum_size",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { schedule | force = "" }))
          "schedule must be a valid single-line",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { schedule | force = "daily\\nfoo" }))
          "schedule must be a valid single-line",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { disk_guard_interval | force = "hourly\nExecStart=/bin/sh" }))
          "disk_guard_interval must be a valid single-line",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { disk_guard_interval | force = "*:0/15\\bad" }))
          "disk_guard_interval must be a valid single-line",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_state_dir | force = "/nix/store/bad-state" }))
          "mantle_state_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/tmp/bad-store" }))
          "mantle_store_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { aspen_coord_state_root | force = "/nix/store/molten" }))
          "aspen_coord_state_root",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
