# Native Zero-Nix OnixOS `systemd-host` `britton-desktop` Storage, ZFS,
# Cgroup Memory Protection, Time Sync, Wake-on-LAN, Sleep Masks, Udev, and FUSE3.
#
# Parity target:
#   - machines/britton-desktop/configuration.nix
#   - machines/britton-desktop/build-storage.nix
#   - machines/britton-desktop/disko.nix
#
# Provides:
#   - `datapool` extra ZFS pool import (`zfs-import-datapool.service`),
#     `zfs-mount.service`, `build-storage-zfs-properties.service` (quotas +
#     mountpoints), `zfs` kernel module, and `spl.spl_hostid=0x07e6df3e`
#   - `zfs.zfs_arc_max=10737418240` + `zfs.zfs_bclone_enabled=0` +
#     `amd_pstate=active` in `kernel.params` AND live `tmpfiles` `/sys/module/zfs/parameters/*`
#   - `/tmp` on `datapool/tmp` (drop-in over `host-common`'s `tmp.mount` so
#     composition merges with zero conflicts) + 3d `/tmp` / 14d `/var/tmp` tmpfiles cleanup
#   - `cargo-target-prune.{service,timer}` in pure Nushell + `flock` with
#     datapool capacity pressure windows (>= 85% -> 2d/1d vs 7d/3d)
#   - `agents.slice` (CPUWeight 50, IOWeight 50, MemoryHigh 32G, MemoryMax 40G),
#     `user-1555.slice` (MemoryLow 6G, SocketBindDeny tcp:8776), and `user.slice`,
#     `user@.service`, `system.slice`, `sshd.service`, `tailscaled.service`
#     `MemoryLow` / `CPUWeight` cgroup drop-ins
#   - `chrony` (`chronyd.service`, `/etc/chrony.conf`, masked `systemd-timesyncd.service`)
#   - Sleep-target masks (`sleep`, `suspend`, `hibernate`, `hybrid-sleep`)
#   - `enp13s0` Wake-on-LAN (`systemd.link` + `wakeonlan-enp13s0.service`)
#   - Desktop USB/hidraw udev rules (Qualcomm EDL, Kindle/block, Rockchip
#     Maskrom, SDWire, Elgato Stream Deck)
#   - `fuse3` (`user_allow_other` in `/etc/fuse.conf` + setuid `fusermount3` wrapper)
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
  let is_hex8 = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{8}$" v
  in
  let is_zfs_size = fun v =>
    std.is_string v && std.string.is_match "^[1-9][0-9]*[KMGT]$" v
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let Hex8 = std.contract.from_predicate is_hex8 in
  let ZfsSize = std.contract.from_predicate is_zfs_size in

  let _validate_settings_impl = fun cfg =>
    if !(is_safe_token cfg.pool_name) then
      'Error { message = "britton-desktop-storage: pool_name must be a non-empty token" }
    else if !(is_hex8 cfg.host_id) then
      'Error { message = "britton-desktop-storage: host_id must be 8 lowercase hex digits" }
    else if cfg.zfs_arc_max_bytes < 1073741824 then
      'Error { message = "britton-desktop-storage: zfs_arc_max_bytes must be >= 1 GiB (1073741824)" }
    else if cfg.datapool_pressure_percent < 50 || cfg.datapool_pressure_percent > 99 then
      'Error { message = "britton-desktop-storage: datapool_pressure_percent must be in 50..=99" }
    else if cfg.pressure_stale_target_days > cfg.stale_target_days then
      'Error { message = "britton-desktop-storage: pressure_stale_target_days must be <= stale_target_days" }
    else if cfg.pressure_stale_worktree_days > cfg.stale_worktree_days then
      'Error { message = "britton-desktop-storage: pressure_stale_worktree_days must be <= stale_worktree_days" }
    else if std.array.length cfg.chrony_ntp_servers == 0 then
      'Error { message = "britton-desktop-storage: chrony_ntp_servers must be non-empty" }
    else if !(is_safe_token cfg.wol_interface) then
      'Error { message = "britton-desktop-storage: wol_interface must be a valid interface name" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/britton-desktop-storage",
        description = "Zero-Nix native OnixOS britton-desktop host storage, datapool ZFS import/mount/ARC/bclone tuning, /tmp on datapool/tmp (3d cleanup), cargo-target-prune, agents.slice & user-1555.slice MemoryLow cgroups, chrony, sleep-target masks, enp13s0 WoL, desktop udev rules, and fuse3.",
        categories = ["storage", "zfs", "system", "hardware"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host ZFS units, tmpfiles, kernel params, cgroup slices/drop-ins, chronyd, sleep masks, Wake-on-LAN, udev rules, and setuid fusermount3.",
          },
        ],
      },
      packages = [
        "chrony",
        "coreutils",
        "ethtool",
        "findutils",
        "fuse3",
        "git",
        "nushell",
        "util-linux-bin=util-linux.bin",
        "zfs",
      ],
      roles.host =
        {
          owner_user
            | doc "Primary desktop user owning git workspaces and cargo targets."
            | onix.UnixName
            | default
            = "brittonr",
          owner_uid
            | doc "Numeric UID of owner_user (used for user-<uid>.slice)."
            | std.number.Nat
            | default
            = 1555,
          owner_home
            | doc "Home directory of owner_user."
            | AbsolutePath
            | default
            = "/home/brittonr",
          pool_name
            | doc "Extra ZFS pool name imported on boot."
            | SafeToken
            | default
            = "datapool",
          host_id
            | doc "8-hex-digit SPL hostid matching networking.hostId for ZFS pool import."
            | Hex8
            | default
            = "07e6df3e",
          zfs_arc_max_bytes
            | doc "Maximum ZFS ARC size in bytes (10 GiB = 10737418240)."
            | onix.PositiveInteger
            | default
            = 10737418240,
          zfs_bclone_enabled
            | doc "OpenZFS block cloning toggle (0 disables copy_file_range deadlock)."
            | std.number.Nat
            | default
            = 0,
          amd_pstate_mode
            | doc "AMD P-State kernel parameter mode (active for Ryzen 9 9950X3D)."
            | SafeToken
            | default
            = "active",
          git_dataset | SafeToken | default = "datapool/git",
          git_root | AbsolutePath | default = "/home/brittonr/git",
          git_quota | ZfsSize | default = "800G",
          cargo_target_dataset | SafeToken | default = "datapool/cargo-target",
          cargo_target_quota | ZfsSize | default = "900G",
          kache_dataset | SafeToken | default = "datapool/kache-nix",
          kache_quota | ZfsSize | default = "128G",
          tmp_dataset | SafeToken | default = "datapool/tmp",
          tmp_quota | ZfsSize | default = "320G",
          tmp_age
            | doc "systemd-tmpfiles age limit for /tmp on datapool/tmp."
            | SafeToken
            | default
            = "3d",
          var_tmp_age
            | doc "systemd-tmpfiles age limit for /var/tmp."
            | SafeToken
            | default
            = "14d",
          override_tmp_mount_dropin
            | doc "Override host-common's tmp.mount via systemd drop-in (true) instead of defining a conflicting tmp.mount unit."
            | Bool
            | default
            = true,
          manage_zfs_mount
            | doc "Emit zfs-mount.service directly (true) or attach an ordering drop-in to onixos-host-base's zfs-mount.service (false)."
            | Bool
            | default
            = true,
          tmpfiles_tmp_config_name
            | doc "Filename under /etc/tmpfiles.d/ for the /tmp and /var/tmp age policy (use a non-tmp.conf name when composed with onixos-host-base)."
            | SafeToken
            | default
            = "tmp.conf",
          stale_target_days | onix.PositiveInteger | default = 7,
          stale_worktree_days | onix.PositiveInteger | default = 3,
          datapool_pressure_percent | onix.PositiveInteger | default = 85,
          pressure_stale_target_days | onix.PositiveInteger | default = 2,
          pressure_stale_worktree_days | onix.PositiveInteger | default = 1,
          prune_calendar
            | doc "systemd OnCalendar schedule for cargo-target-prune.timer."
            | onix.NonEmptyString
            | default
            = "00/6:00",
          agents_cpu_weight | onix.PositiveInteger | default = 50,
          agents_io_weight | onix.PositiveInteger | default = 50,
          agents_memory_high | ZfsSize | default = "32G",
          agents_memory_max | ZfsSize | default = "40G",
          user_memory_low | ZfsSize | default = "6G",
          system_memory_low | ZfsSize | default = "4G",
          control_plane_memory_low | ZfsSize | default = "256M",
          control_plane_cpu_weight | onix.PositiveInteger | default = 200,
          radicle_node_bind_deny
            | doc "SocketBindDeny applied to user-<uid>.slice so personal Radicle cannot claim managed Radicle port."
            | SafeToken
            | default
            = "tcp:8776",
          chrony_ntp_servers
            | doc "NTP pool servers configured in /etc/chrony.conf."
            | Array SafeToken
            | default
            = [
              "0.nixos.pool.ntp.org",
              "1.nixos.pool.ntp.org",
              "2.nixos.pool.ntp.org",
              "3.nixos.pool.ntp.org",
            ],
          wol_interface
            | doc "Wired NIC enabling Wake-on-LAN magic packets."
            | SafeToken
            | default
            = "enp13s0",
          mask_sleep_targets
            | doc "Mask sleep/suspend/hibernate/hybrid-sleep targets to /dev/null."
            | Bool
            | default
            = true,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let user_slice_name = "user-%{std.to_string cfg.owner_uid}.slice" in

      let zfs_import_nu = m%"
        #!%{p.nushell}/bin/nu
        let pool = %{nu_quote cfg.pool_name}
        let check = (^%{p.zfs}/bin/zpool list -H -o name $pool | complete)
        if $check.exit_code == 0 {
          exit 0
        }
        let by_id = (^%{p.zfs}/bin/zpool import -N -d /dev/disk/by-id $pool | complete)
        if $by_id.exit_code == 0 {
          exit 0
        }
        ^%{p.zfs}/bin/zpool import -N $pool
      "% in

      let zfs_properties_nu = m%"
        #!%{p.nushell}/bin/nu
        def dataset_exists [ds: string] {
          (^%{p.zfs}/bin/zfs list -H -o name $ds | complete).exit_code == 0
        }

        let git_ds = %{nu_quote cfg.git_dataset}
        let git_root = %{nu_quote cfg.git_root}
        if (dataset_exists $git_ds) {
          let cur_mp = (^%{p.zfs}/bin/zfs get -H -o value mountpoint $git_ds | str trim)
          if $cur_mp != $git_root {
            ^%{p.zfs}/bin/zfs set $"mountpoint=($git_root)" $git_ds
          }
          ^%{p.zfs}/bin/zfs set %{nu_quote "quota=%{cfg.git_quota}"} $git_ds
        }

        if (dataset_exists %{nu_quote cfg.cargo_target_dataset}) {
          ^%{p.zfs}/bin/zfs set %{nu_quote "quota=%{cfg.cargo_target_quota}"} %{nu_quote cfg.cargo_target_dataset}
        }
        if (dataset_exists %{nu_quote cfg.kache_dataset}) {
          ^%{p.zfs}/bin/zfs set %{nu_quote "quota=%{cfg.kache_quota}"} %{nu_quote cfg.kache_dataset}
        }
        if (dataset_exists %{nu_quote cfg.tmp_dataset}) {
          ^%{p.zfs}/bin/zfs set %{nu_quote "quota=%{cfg.tmp_quota}"} %{nu_quote cfg.tmp_dataset}
        }
      "% in

      let cargo_target_prune_nu = m%"
        #!%{p.nushell}/bin/nu
        let git_root = %{nu_quote cfg.git_root}
        let user_home = %{nu_quote cfg.owner_home}
        let shared_target = ($user_home | path join ".cargo-target")
        let pool_name = %{nu_quote cfg.pool_name}

        mut stale_days = %{std.to_string cfg.stale_target_days}
        mut stale_worktree_days = %{std.to_string cfg.stale_worktree_days}

        let cap_res = (^%{p.zfs}/bin/zpool list -H -o capacity $pool_name | complete)
        if $cap_res.exit_code == 0 {
          let cap_str = ($cap_res.stdout | str trim | str trim --char '%')
          if ($cap_str | is-not-empty) {
            let cap = (try { $cap_str | into int } catch { 0 })
            if $cap >= %{std.to_string cfg.datapool_pressure_percent} {
              print $"cargo-target-prune: ($pool_name) at ($cap)% capacity, using pressure windows"
              $stale_days = %{std.to_string cfg.pressure_stale_target_days}
              $stale_worktree_days = %{std.to_string cfg.pressure_stale_worktree_days}
            }
          }
        }

        def is_idle [dir: string, max_days: int] {
          let recent = (^%{p.findutils}/bin/find $dir -xdev -type f -mtime $"-($max_days)" -print -quit | complete)
          ($recent.stdout | str trim | is-empty)
        }

        def remove_dir [dir: string] {
          print $"cargo-target-prune: removing stale build output ($dir)"
          ^%{p.coreutils}/bin/rm -rf --one-file-system -- $dir
        }

        def prune_target [target_dir: string, require_git_ignore: bool, max_days: int] {
          if not (($target_dir | path join "CACHEDIR.TAG") | path exists) {
            return
          }
          if $require_git_ignore {
            let parent = ($target_dir | path dirname)
            let chk = (^%{p.git}/bin/git -C $parent check-ignore -q $target_dir | complete)
            if $chk.exit_code != 0 {
              return
            }
          }
          if not (is_idle $target_dir $max_days) {
            return
          }
          remove_dir $target_dir
        }

        if ($git_root | path exists) {
          let git_targets = (^%{p.findutils}/bin/find $git_root -xdev -type d "(" -name target -o -name .cargo-target ")" -prune -print | lines | where {|p| $p | is-not-empty })
          for target_dir in $git_targets {
            prune_target $target_dir true $stale_days
          }
        }

        let extra_targets = (try { ls --short-names $user_home | where type == dir and ($it.name | str starts-with ".cargo-target-") | each {|e| $user_home | path join $e.name } } catch { [] })
        for target_dir in $extra_targets {
          prune_target $target_dir false $stale_days
        }

        let worktree_roots = [
          ($user_home | path join ".gemini" "antigravity-cli" "worktrees"),
          ($user_home | path join ".herdr" "worktrees"),
          ($user_home | path join ".local" "state" "worktrees"),
        ]
        for wt_root in $worktree_roots {
          if ($wt_root | path exists) {
            let wt_targets = (^%{p.findutils}/bin/find $wt_root -xdev -type d "(" -name target -o -name .cargo-target ")" -prune -print | lines | where {|p| $p | is-not-empty })
            for target_dir in $wt_targets {
              prune_target $target_dir false $stale_worktree_days
            }
          }
        }

        if (($shared_target | path join "CACHEDIR.TAG") | path exists) {
          let entries = (try { ls --short-names $shared_target | where type == dir | get name } catch { [] })
          for name in $entries {
            let entry = ($shared_target | path join $name)
            if $name in ["producer-work", "repo-targets", "worktrees"] {
              let children = (try { ls --short-names $entry | where type == dir | get name } catch { [] })
              for cname in $children {
                let child = ($entry | path join $cname)
                if (is_idle $child $stale_days) {
                  remove_dir $child
                }
              }
            } else {
              if (is_idle $entry $stale_days) {
                remove_dir $entry
              }
            }
          }
        }
      "% in

      let chrony_conf =
        (
          cfg.chrony_ntp_servers
          |> std.array.map (fun s => "pool %{s} iburst")
          |> std.string.join "\n"
        )
        ++ "\n"
        ++ m%"
          driftfile /var/lib/chrony/chrony.drift
          makestep 1.0 3
          rtcsync
          logdir /var/log/chrony
        "%
      in

      let udev_rules_text = m%"
        # Qualcomm EDL mode access
        SUBSYSTEM=="usb", ATTRS{idVendor}=="05c6", ATTRS{idProduct}=="9008", MODE="0666"
        SUBSYSTEM=="block", ENV{ID_VENDOR_ID}=="1949", ENV{ID_MODEL_ID}=="0324", TAG+="uaccess"
        # Rockchip Maskrom/Loader
        SUBSYSTEM=="usb", ATTR{idVendor}=="2207", MODE="0660", GROUP="wheel"
        # SDWire (Realtek card reader with mux control)
        SUBSYSTEM=="usb", ATTR{idVendor}=="0bda", ATTR{idProduct}=="0316", MODE="0660", GROUP="wheel"
        # Elgato Stream Deck (OpenDeck)
        SUBSYSTEM=="usb", ATTRS{idVendor}=="0fd9", MODE="0660", TAG+="uaccess"
        KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="0fd9", MODE="0660", TAG+="uaccess"
      "% in

      let tmp_mount_dropin =
        if cfg.override_tmp_mount_dropin then
          {
            "tmp.mount" = {
              "10-datapool-tmp.conf" = m%"
                [Unit]
                Description=Temporary Directory /tmp on %{cfg.tmp_dataset}
                After=zfs-import-%{cfg.pool_name}.service zfs-mount.service
                Wants=zfs-import-%{cfg.pool_name}.service

                [Mount]
                What=%{cfg.tmp_dataset}
                Type=zfs
                Options=
                Options=defaults,noatime,nofail
              "%,
            },
          }
        else
          {}
      in
      let tmp_mount_unit =
        if cfg.override_tmp_mount_dropin then
          {}
        else
          {
            "tmp.mount" = {
              sections = {
                Unit = {
                  Description = "Temporary Directory /tmp on %{cfg.tmp_dataset}",
                  ConditionPathIsSymbolicLink = "!/tmp",
                  DefaultDependencies = "no",
                  Conflicts = "umount.target",
                  Before = "local-fs.target umount.target",
                  After = "zfs-import-%{cfg.pool_name}.service zfs-mount.service",
                  Wants = "zfs-import-%{cfg.pool_name}.service",
                },
                Mount = {
                  What = cfg.tmp_dataset,
                  Where = "/tmp",
                  Type = "zfs",
                  Options = "defaults,noatime,nofail",
                },
              },
              wanted_by = ["local-fs.target"],
            },
          }
      in

      let sleep_mask_files =
        if cfg.mask_sleep_targets then
          {
            "systemd/system/sleep.target".link = "/dev/null",
            "systemd/system/suspend.target".link = "/dev/null",
            "systemd/system/hibernate.target".link = "/dev/null",
            "systemd/system/hybrid-sleep.target".link = "/dev/null",
          }
        else
          {}
      in

      {
        output.host = {
          users.chrony = {
            group = "chrony",
            home = "/var/lib/chrony",
            description = "Chrony NTP daemon",
          },
          groups.chrony = {},
          packages = [
            p.chrony,
            p.ethtool,
            p.fuse3,
            p.nushell,
            p.zfs,
          ],
          wrappers.fusermount3 = {
            source = "%{p.fuse3}/bin/fusermount3",
            setuid = true,
            group = "root",
            permissions = "u+rwx,g+rx,o+rx",
          },
          kernel = {
            modules = ["zfs"],
            params = [
              "amd_pstate=%{cfg.amd_pstate_mode}",
              "spl.spl_hostid=0x%{cfg.host_id}",
              "zfs.zfs_arc_max=%{std.to_string cfg.zfs_arc_max_bytes}",
              "zfs.zfs_bclone_enabled=%{std.to_string cfg.zfs_bclone_enabled}",
            ],
          },
          sysctl = {
            "kernel.perf_event_paranoid" = "-1",
            "kernel.sysrq" = "176",
          },
          tmpfiles = [
            "w /sys/module/zfs/parameters/zfs_bclone_enabled - - - - %{std.to_string cfg.zfs_bclone_enabled}",
            "w /sys/module/zfs/parameters/zfs_arc_max - - - - %{std.to_string cfg.zfs_arc_max_bytes}",
            "d %{cfg.owner_home}/.local/state 0755 %{cfg.owner_user} %{cfg.owner_user} -",
          ],
          network = std.record.from_array [
            {
              field = "10-%{cfg.wol_interface}-wol.link",
              value = m%"
                [Match]
                OriginalName=%{cfg.wol_interface}

                [Link]
                WakeOnLan=magic
              "%,
            },
          ],
          udev_rules = {
            "99-britton-desktop-devices.rules" = udev_rules_text,
          },
          dropins =
            {
              "user.slice" = {
                "10-britton-desktop-memory-low.conf" = "[Slice]\nMemoryLow=%{cfg.user_memory_low}\n",
              },
              "user@.service" = {
                "10-britton-desktop-memory-low.conf" = "[Service]\nMemoryLow=%{cfg.user_memory_low}\n",
              },
              "system.slice" = {
                "10-britton-desktop-memory-low.conf" = "[Slice]\nMemoryLow=%{cfg.system_memory_low}\n",
              },
              "sshd.service" = {
                "10-britton-desktop-control-plane.conf" = "[Service]\nMemoryLow=%{cfg.control_plane_memory_low}\nCPUWeight=%{std.to_string cfg.control_plane_cpu_weight}\n",
              },
              "tailscaled.service" = {
                "10-britton-desktop-control-plane.conf" = "[Service]\nMemoryLow=%{cfg.control_plane_memory_low}\nCPUWeight=%{std.to_string cfg.control_plane_cpu_weight}\n",
              },
            }
            & tmp_mount_dropin
            & (
              if cfg.manage_zfs_mount then
                {}
              else
                {
                  "zfs-mount.service" = {
                    "10-britton-desktop-datapool.conf" = m%"
                      [Unit]
                      After=zfs-import-%{cfg.pool_name}.service
                    "%,
                  },
                }
            ),
          files =
            {
              "fuse.conf".text = "user_allow_other\n",
              "chrony.conf".text = chrony_conf,
              "systemd/system/systemd-timesyncd.service".link = "/dev/null",
              "systemd/journald.conf.d/britton-desktop-storage.conf".text = m%"
                [Journal]
                SystemMaxUse=1G
                RuntimeMaxUse=512M
                MaxRetentionSec=14day
              "%,
              "britton-desktop/bin/zfs-import-pool.nu" = { text = zfs_import_nu, mode = "0755" },
              "britton-desktop/bin/zfs-properties.nu" = { text = zfs_properties_nu, mode = "0755" },
              "britton-desktop/bin/cargo-target-prune.nu" = { text = cargo_target_prune_nu, mode = "0755" },
            }
            & std.record.from_array [
              {
                field = "tmpfiles.d/%{cfg.tmpfiles_tmp_config_name}",
                value.text = m%"
                  D /tmp 1777 root root %{cfg.tmp_age}
                  q /var/tmp 1777 root root %{cfg.var_tmp_age}
                "%,
              },
            ]
            & sleep_mask_files,
          units =
            {
              "zfs-import-%{cfg.pool_name}.service" = {
                sections = {
                  Unit = {
                    Description = "Import ZFS pool %{cfg.pool_name}",
                    DefaultDependencies = "no",
                    After = ["systemd-udev-settle.service", "cryptsetup.target"],
                    Before = ["zfs-mount.service", "local-fs.target"],
                  },
                  Service = {
                    Type = "oneshot",
                    RemainAfterExit = "yes",
                    ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/britton-desktop/bin/zfs-import-pool.nu",
                  },
                },
                wanted_by = ["zfs-import.target", "local-fs.target"],
              },
            }
            & (
              if cfg.manage_zfs_mount then
                {
                  "zfs-mount.service" = {
                    sections = {
                      Unit = {
                        Description = "Mount ZFS filesystems",
                        DefaultDependencies = "no",
                        After = "zfs-import-%{cfg.pool_name}.service",
                        Before = "local-fs.target",
                      },
                      Service = {
                        Type = "oneshot",
                        RemainAfterExit = "yes",
                        ExecStart = "%{p.zfs}/bin/zfs mount -a",
                      },
                    },
                    wanted_by = ["local-fs.target"],
                  },
                }
              else
                {}
            )
            & {
              "build-storage-zfs-properties.service" = {
                sections = {
                  Unit = {
                    Description = "Enforce ZFS quotas and mountpoints on %{cfg.pool_name}",
                    After = ["zfs-mount.service", "zfs-import-%{cfg.pool_name}.service"],
                    Requires = "zfs-import-%{cfg.pool_name}.service",
                  },
                  Service = {
                    Type = "oneshot",
                    RemainAfterExit = "yes",
                    ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/britton-desktop/bin/zfs-properties.nu",
                  },
                },
                wanted_by = ["multi-user.target"],
              },
              "cargo-target-prune.service" = {
                sections = {
                  Unit = {
                    Description = "Remove inactive Cargo target directories from build storage",
                    ConditionPathIsMountPoint = cfg.git_root,
                  },
                  Service = {
                    Type = "oneshot",
                    User = cfg.owner_user,
                    ExecStart = "%{p."util-linux-bin"}/bin/flock -n %{cfg.owner_home}/.local/state/cargo-target-prune.lock %{p.nushell}/bin/nu --no-config-file /etc/britton-desktop/bin/cargo-target-prune.nu",
                    Nice = "19",
                    IOSchedulingClass = "idle",
                  },
                },
              },
              "cargo-target-prune.timer" = {
                sections = {
                  Unit = {
                    Description = "Stale Cargo target cleanup",
                  },
                  Timer = {
                    OnCalendar = cfg.prune_calendar,
                    Persistent = "true",
                    RandomizedDelaySec = "30m",
                    Unit = "cargo-target-prune.service",
                  },
                },
                wanted_by = ["timers.target"],
              },
              "agents.slice" = {
                sections = {
                  Unit = {
                    Description = "Bounded slice for builds and dispatched agents",
                  },
                  Slice = {
                    CPUWeight = cfg.agents_cpu_weight,
                    IOWeight = cfg.agents_io_weight,
                    MemoryHigh = cfg.agents_memory_high,
                    MemoryMax = cfg.agents_memory_max,
                  },
                },
              },
              "%{user_slice_name}" = {
                sections = {
                  Unit = {
                    Description = "User slice for UID %{std.to_string cfg.owner_uid} with protected working set",
                  },
                  Slice = {
                    MemoryLow = cfg.user_memory_low,
                    SocketBindDeny = cfg.radicle_node_bind_deny,
                  },
                },
              },
              "chronyd.service" = {
                sections = {
                  Unit = {
                    Description = "Chrony NTP client/server",
                    After = "network.target",
                    Before = "time-sync.target",
                    Wants = "time-sync.target",
                    Conflicts = "systemd-timesyncd.service",
                  },
                  Service = {
                    Type = "forking",
                    PIDFile = "/run/chrony/chronyd.pid",
                    ExecStart = "%{p.chrony}/bin/chronyd -u chrony -f /etc/chrony.conf",
                    RuntimeDirectory = "chrony",
                    StateDirectory = "chrony",
                    LogsDirectory = "chrony",
                    Restart = "on-failure",
                    RestartSec = "5s",
                    ProtectHome = "true",
                    ProtectSystem = "full",
                    PrivateTmp = "true",
                  },
                },
                wanted_by = ["multi-user.target"],
              },
              "wakeonlan-%{cfg.wol_interface}.service" = {
                sections = {
                  Unit = {
                    Description = "Enable Wake-on-LAN magic packets on %{cfg.wol_interface}",
                    After = "sys-subsystem-net-devices-%{cfg.wol_interface}.device",
                    BindsTo = "sys-subsystem-net-devices-%{cfg.wol_interface}.device",
                  },
                  Service = {
                    Type = "oneshot",
                    RemainAfterExit = "yes",
                    ExecStart = "%{p.ethtool}/bin/ethtool -s %{cfg.wol_interface} wol g",
                  },
                },
                wanted_by = ["multi-user.target", "sys-subsystem-net-devices-%{cfg.wol_interface}.device"],
              },
            }
            & tmp_mount_unit,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        chrony = "/nix/store/00000000000000000000000000000000-chrony",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        ethtool = "/nix/store/00000000000000000000000000000000-ethtool",
        findutils = "/nix/store/00000000000000000000000000000000-findutils",
        fuse3 = "/nix/store/00000000000000000000000000000000-fuse3",
        git = "/nix/store/00000000000000000000000000000000-git",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        "util-linux-bin" = "/nix/store/00000000000000000000000000000000-util-linux-bin",
        zfs = "/nix/store/00000000000000000000000000000000-zfs",
      }
      in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "britton-desktop-storage",
              role_name = 'host,
              instance_name = "britton-desktop-storage",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let sample = sample_out.host | onix.host.HostOutput in
      let host_base_compat =
        (
          impl (
            onix.testing.mock_args {
              service = "britton-desktop-storage",
              role_name = 'host,
              instance_name = "britton-desktop-storage",
              machine_name = "britton-desktop",
              settings =
                defaults
                & {
                  manage_zfs_mount | force = false,
                  tmpfiles_tmp_config_name | force = "10-britton-desktop-tmp.conf",
                },
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # JSON-serializable defaults & strict zero-Nix / zero-Clan-vars invariants
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sample_out,
        credentials.assert_zero_clan_vars sample_out,
        !(std.record.has_field "artifacts" sample_out),

        # ZFS datapool import/mount + kernel params + live tmpfiles
        std.array.elem "zfs" sample.kernel.modules,
        std.array.elem "zfs.zfs_arc_max=10737418240" sample.kernel.params,
        std.array.elem "zfs.zfs_bclone_enabled=0" sample.kernel.params,
        std.array.elem "spl.spl_hostid=0x07e6df3e" sample.kernel.params,
        std.array.elem "w /sys/module/zfs/parameters/zfs_bclone_enabled - - - - 0" sample.tmpfiles,
        std.record.has_field "zfs-import-datapool.service" sample.units,
        std.record.has_field "zfs-mount.service" sample.units,
        std.record.has_field "build-storage-zfs-properties.service" sample.units,

        # /tmp on datapool/tmp (drop-in over host-common's tmp.mount) + 3d cleanup
        !(std.record.has_field "tmp.mount" sample.units),
        std.string.contains "What=datapool/tmp" sample.dropins."tmp.mount"."10-datapool-tmp.conf",
        std.string.contains "D /tmp 1777 root root 3d" sample.files."tmpfiles.d/tmp.conf".text,

        # cargo-target-prune service & timer
        std.string.contains "flock -n /home/brittonr/.local/state/cargo-target-prune.lock" sample.units."cargo-target-prune.service".sections.Service.ExecStart,
        sample.units."cargo-target-prune.timer".sections.Timer.OnCalendar == "00/6:00",
        sample.units."cargo-target-prune.timer".wanted_by == ["timers.target"],

        # agents.slice & user-1555.slice MemoryLow cgroups
        sample.units."agents.slice".sections.Slice.MemoryHigh == "32G",
        sample.units."agents.slice".sections.Slice.MemoryMax == "40G",
        sample.units."user-1555.slice".sections.Slice.MemoryLow == "6G",
        sample.units."user-1555.slice".sections.Slice.SocketBindDeny == "tcp:8776",
        std.string.contains "MemoryLow=6G" sample.dropins."user.slice"."10-britton-desktop-memory-low.conf",
        std.string.contains "MemoryLow=4G" sample.dropins."system.slice"."10-britton-desktop-memory-low.conf",

        # chrony + sleep-target masks
        std.record.has_field "chronyd.service" sample.units,
        sample.files."systemd/system/systemd-timesyncd.service".link == "/dev/null",
        sample.files."systemd/system/sleep.target".link == "/dev/null",
        sample.files."systemd/system/suspend.target".link == "/dev/null",
        sample.files."systemd/system/hibernate.target".link == "/dev/null",
        sample.files."systemd/system/hybrid-sleep.target".link == "/dev/null",

        # enp13s0 Wake-on-LAN, desktop udev rules, fuse3
        std.string.contains "WakeOnLan=magic" sample.network."10-enp13s0-wol.link",
        std.string.contains "ethtool -s enp13s0 wol g" sample.units."wakeonlan-enp13s0.service".sections.Service.ExecStart,
        std.string.contains "05c6" sample.udev_rules."99-britton-desktop-devices.rules",
        std.string.contains "2207" sample.udev_rules."99-britton-desktop-devices.rules",
        std.string.contains "0316" sample.udev_rules."99-britton-desktop-devices.rules",
        std.string.contains "0fd9" sample.udev_rules."99-britton-desktop-devices.rules",
        sample.files."fuse.conf".text == "user_allow_other\n",
        sample.wrappers.fusermount3.setuid && sample.wrappers.fusermount3.source == "/nix/store/00000000000000000000000000000000-fuse3/bin/fusermount3",

        # onixos-host-base ZFS composition mode (no zfs-mount.service or tmp.conf collision)
        !(std.record.has_field "zfs-mount.service" host_base_compat.units),
        std.string.contains "After=zfs-import-datapool.service" host_base_compat.dropins."zfs-mount.service"."10-britton-desktop-datapool.conf",
        !(std.record.has_field "tmpfiles.d/tmp.conf" host_base_compat.files),
        std.string.contains "D /tmp 1777 root root 3d" host_base_compat.files."tmpfiles.d/10-britton-desktop-tmp.conf".text,

        # Negative contract validation
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { host_id | force = "not-hex!" }))
          "8 lowercase hex digits",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { zfs_arc_max_bytes | force = 1024 }))
          "must be >= 1 GiB",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
