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
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let has_path_traversal = fun v =>
    std.is_string v && std.string.is_match "(^|/)\\.\\.(/|$)" v
  in
  let is_safe_absolute_path = fun v =>
    std.is_string v
    && std.string.length v > 1
    && std.string.is_match "^/[A-Za-z0-9._/+:-]+$" v
    && !(std.string.is_match "/$" v)
    && !(std.string.is_match "//" v)
    && !(std.string.is_match "(^|/)\\.(/|$)" v)
    && !(has_path_traversal v)
  in
  let parent_dir = fun path =>
    let parts = std.string.split "/" path in
    let len = std.array.length parts in
    if len <= 2 then
      "/"
    else
      std.array.slice 0 (len - 1) parts |> std.string.join "/"
  in
  let is_under_onixos_var = fun path =>
    path == "/nix/var/onixos" || std.string.is_match "^/nix/var/onixos/" path
  in
  let is_valid_onix_bin = fun v =>
    std.is_string v
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(has_path_traversal v)
    && std.string.is_match "^/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+/bin/onix$" v
  in
  let is_positive_int = fun v =>
    std.is_number v && std.number.is_integer v && v >= 1
  in
  let is_valid_disk_used_pct = fun v =>
    std.is_number v && std.number.is_integer v && v >= 50 && v <= 95
  in
  let is_valid_schedule = fun v =>
    std.is_string v
    && std.string.length (std.string.trim v) > 0
    && std.string.is_match "^[A-Za-z0-9*,./:@~ +-]+$" v
  in
  let is_valid_vacuum_size = fun v =>
    std.is_string v && std.string.is_match "^[1-9][0-9]*[KMGTP]?$" v
  in
  let SafeAbsolutePath =
    std.contract.custom (fun label value =>
      if is_safe_absolute_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid path '%{std.to_string value}': must match ^/[A-Za-z0-9._/+:-]+$ without '..' or trailing '/'"
        |> std.contract.blame
    )
  in
  let LockFilePath =
    std.contract.custom (fun label value =>
      if is_safe_absolute_path value && parent_dir value != "/" then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid lock_file '%{std.to_string value}': must be a safe path inside a non-root parent directory"
        |> std.contract.blame
    )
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
  let DiskUsedPct =
    std.contract.custom (fun label value =>
      if is_valid_disk_used_pct value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid max_disk_used_pct '%{std.to_string value}': must be an integer in 50..=95"
        |> std.contract.blame
    )
  in
  let ScheduleString =
    std.contract.custom (fun label value =>
      if is_valid_schedule value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid systemd calendar schedule '%{std.to_string value}': must match ^[A-Za-z0-9*,./:@~ +-]+$ and be non-empty"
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
    if has_onix_bin && has_path_traversal cfg.onix_bin then
      'Error { message = "onixos-gc: onix_bin rejects path traversal '..'" }
    else if has_onix_bin && !(is_valid_onix_bin cfg.onix_bin) then
      'Error { message = "onixos-gc: invalid onix_bin '%{std.to_string cfg.onix_bin}' (expected /nix/store/<32-char-hash>-<name>/bin/onix)" }
    else if !(is_valid_schedule cfg.schedule) then
      'Error { message = "onixos-gc: schedule must be a valid single-line systemd calendar expression without backslashes or control characters" }
    else if !(is_valid_schedule cfg.disk_guard_interval) then
      'Error { message = "onixos-gc: disk_guard_interval must be a valid single-line systemd calendar expression without backslashes or control characters" }
    else if !(is_positive_int cfg.keep_generations) then
      'Error { message = "onixos-gc: keep_generations must be a positive integer (>= 1)" }
    else if !(is_positive_int cfg.min_free_gb) then
      'Error { message = "onixos-gc: min_free_gb must be a positive integer (>= 1)" }
    else if !(is_valid_disk_used_pct cfg.max_disk_used_pct) then
      'Error { message = "onixos-gc: max_disk_used_pct must be an integer in 50..=95" }
    else if !(is_valid_vacuum_size cfg.journal_vacuum_size) then
      'Error { message = "onixos-gc: journal_vacuum_size must match ^[1-9][0-9]*[KMGTP]?$" }
    else if !(is_safe_absolute_path cfg.store_dir) then
      'Error { message = "onixos-gc: store_dir must be a safe non-root absolute path without '..' or metacharacters" }
    else if !(is_safe_absolute_path cfg.gc_roots_dir) then
      'Error { message = "onixos-gc: gc_roots_dir must be a safe non-root absolute path without '..' or metacharacters" }
    else if !(is_safe_absolute_path cfg.lock_file) then
      'Error { message = "onixos-gc: lock_file must be a safe non-root absolute path without '..' or metacharacters" }
    else if parent_dir cfg.lock_file == "/" then
      'Error { message = "onixos-gc: lock_file must live inside a non-root parent directory (cannot be directly under '/')" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/onixos-gc",
        description = "Native OnixOS store garbage collection (onix gc), periodic ENOSPC disk-headroom guard, journal vacuum, and hard masking of legacy nix-gc units.",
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
            | ScheduleString
            | default
            = "daily",
          disk_guard_interval
            | doc "Systemd OnCalendar schedule for the ENOSPC disk headroom guard (default: every 15 minutes)."
            | ScheduleString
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
            | DiskUsedPct
            | default
            = 85,
          journal_vacuum_size
            | doc "Maximum systemd journal disk usage retained by journalctl --vacuum-size."
            | JournalVacuumSize
            | default
            = "200M",
          store_dir
            | doc "OnixOS store directory guarded for disk headroom and garbage collection."
            | SafeAbsolutePath
            | default
            = "/nix/store",
          gc_roots_dir
            | doc "Directory holding OnixOS GC root symlinks."
            | SafeAbsolutePath
            | default
            = "/nix/var/onixos/gcroots",
          lock_file
            | doc "Exclusive flock file coordinating native onix gc with onix-onixos-deploy.sh (must reside in a non-root parent directory)."
            | LockFilePath
            | default
            = "/nix/var/onixos/gc.lock",
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let onix_bin_path =
        if std.record.has_field "onix_bin" cfg then
          cfg.onix_bin
        else
          "%{p.onix}/bin/onix"
      in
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
          gc_lock_file = cfg.lock_file,
          legacy_nix_gc_forbidden = true,
        }
      in
      let disk_guard_nu = m%"
        #!%{p.nushell}/bin/nu
        let store_dir = %{nu_quote cfg.store_dir}
        let gc_roots_dir = %{nu_quote cfg.gc_roots_dir}
        let lock_file = %{nu_quote cfg.lock_file}
        let min_free_gb = %{std.to_string cfg.min_free_gb}
        let max_used_pct = %{std.to_string cfg.max_disk_used_pct}
        let keep_generations = %{std.to_string cfg.keep_generations}

        let df_res = (^%{p.coreutils}/bin/df -Pk -- / $store_dir | complete)
        if $df_res.exit_code != 0 {
          print -e $"onixos-disk-guard: df -Pk failed: ($df_res.stderr | str trim)"
          exit 1
        }

        let rows = ($df_res.stdout | lines | skip 1 | where {|line| ($line | str trim | is-not-empty) })
        if ($rows | is-empty) {
          print -e "onixos-disk-guard: df -Pk returned no filesystem rows"
          exit 1
        }

        mut parsed_count = 0
        mut needs_gc = false
        mut reasons = []
        for row in $rows {
          let parsed = ($row | parse --regex '(?P<avail_kb>\d+)\s+(?P<used_pct>\d+)%\s+(?P<mount>/.*)$')
          if ($parsed | is-empty) {
            print -e $"onixos-disk-guard: unparseable df -Pk row: ($row)"
            exit 1
          }
          $parsed_count = $parsed_count + 1
          let entry = ($parsed | first)
          let avail_kb = ($entry.avail_kb | into int)
          let free_gb = ($avail_kb // 1048576)
          let used_pct = ($entry.used_pct | into int)
          let mount = $entry.mount
          if ($free_gb < $min_free_gb) or ($used_pct >= $max_used_pct) {
            $needs_gc = true
            $reasons = ($reasons | append $"($mount): free=($free_gb)GiB < ($min_free_gb)GiB or used=($used_pct)% >= ($max_used_pct)%")
          }
        }

        if $parsed_count == 0 {
          print -e "onixos-disk-guard: parsed zero filesystem rows from df -Pk"
          exit 1
        }

        if $needs_gc {
          print -e $"onixos-disk-guard: threshold breached \(($reasons | str join '; ')\); vacuuming journal and running native onix gc"
          ^%{p.systemd}/bin/journalctl --vacuum-size=%{cfg.journal_vacuum_size} | complete | ignore
          ^%{onix_bin_path} gc --store-dir $store_dir --onixos-gcroots-dir $gc_roots_dir --lock-file $lock_file --keep-generations $keep_generations --json
        }
      "% in
      let lock_dir = parent_dir cfg.lock_file in
      let tmpfiles_list =
        ["d /nix/var/onixos 0755 root root -"]
        @ (if lock_dir != "/nix/var/onixos" && lock_dir != cfg.gc_roots_dir then ["d %{lock_dir} 0755 root root -"] else [])
        @ (if cfg.gc_roots_dir != "/nix/var/onixos" then ["d %{cfg.gc_roots_dir} 0755 root root -"] else [])
      in
      let rw_paths =
        [cfg.store_dir, "/nix/var/onixos"]
        @ (if !(is_under_onixos_var lock_dir) && lock_dir != cfg.store_dir then [lock_dir] else [])
        @ (if !(is_under_onixos_var cfg.gc_roots_dir) && cfg.gc_roots_dir != lock_dir && cfg.gc_roots_dir != cfg.store_dir then [cfg.gc_roots_dir] else [])
        @ ["-/var/log/journal"]
      in
      {
        output.host = {
          packages = [p.onix],
          tmpfiles = tmpfiles_list,
          files = {
            "onix/gc-policy.json".text = gc_policy_json,
            "onix/bin/onixos-disk-guard.nu" = {
              text = disk_guard_nu,
              mode = "0755",
            },
            "systemd/system/nix-gc.timer".link = "/dev/null",
            "systemd/system/nix-gc.service".link = "/dev/null",
          },
          units = {
            "onixos-gc.service" = {
              sections = {
                Unit = {
                  Description = "Native OnixOS store garbage collection and journal vacuum",
                  ConditionPathExists = "!/etc/initrd-release",
                },
                Service = {
                  Type = "oneshot",
                  ExecStart = [
                    "-%{p.systemd}/bin/journalctl --vacuum-size=%{cfg.journal_vacuum_size}",
                    "%{onix_bin_path} gc --store-dir %{cfg.store_dir} --onixos-gcroots-dir %{cfg.gc_roots_dir} --lock-file %{cfg.lock_file} --keep-generations %{std.to_string cfg.keep_generations} --json",
                  ],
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
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # Defaults JSON-serializable and strictly zero-Nix package list
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        sample.packages == ["/nix/store/00000000000000000000000000000000-onix"],

        # Policy JSON schema & fields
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
        policy.gc_lock_file == "/nix/var/onixos/gc.lock",
        policy.legacy_nix_gc_forbidden == true,
        custom_policy.onix_bin == custom_onix_bin,
        custom_policy.min_free_mb == 40960,
        custom_policy.keep_generations == 5,
        custom_policy.store_dir == "/mnt/store",
        custom_policy.gc_roots_dir == "/var/lib/onixos/gcroots",
        custom_policy.gc_lock_file == "/var/lib/onixos/gc.lock",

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
        std.array.any (fun cmd => std.string.contains "/bin/onix gc --store-dir /nix/store --onixos-gcroots-dir /nix/var/onixos/gcroots --lock-file /nix/var/onixos/gc.lock --keep-generations 3 --json" cmd) gc_exec,
        std.array.any (fun cmd => std.string.contains "--store-dir /mnt/store --onixos-gcroots-dir /var/lib/onixos/gcroots --lock-file /var/lib/onixos/gc.lock --keep-generations 5 --json" cmd) custom_gc_exec,
        !(std.array.any (fun cmd => std.string.contains "nix-store" cmd) gc_exec),
        sample.units."onixos-gc.timer".wanted_by == ["timers.target"],
        sample.units."onixos-gc.timer".sections.Timer.OnCalendar == "daily",

        # Native onixos-disk-guard.service & onixos-disk-guard.timer (never calls nix-store, omits --min-free-mb)
        sample.units."onixos-disk-guard.service".sections.Service.Type == "oneshot",
        std.string.contains "/etc/onix/bin/onixos-disk-guard.nu" guard_exec,
        !(std.string.contains "nix-store" guard_exec),
        !(std.string.contains "nix-store" guard_script),
        !(std.string.contains "--min-free-mb" guard_script),
        std.string.contains "df -Pk -- / $store_dir" guard_script,
        std.string.contains "unparseable df -Pk row" guard_script,
        std.string.contains "journalctl --vacuum-size=200M" guard_script,
        std.string.contains "gc --store-dir $store_dir --onixos-gcroots-dir $gc_roots_dir --lock-file $lock_file --keep-generations $keep_generations --json" guard_script,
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
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
