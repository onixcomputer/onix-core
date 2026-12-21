# Apple Silicon vendor firmware extractor and internal Apple NVMe tuning
# module for native OnixOS systemd hosts (e.g. britton-mac-pro, Apple M2 Ultra
# J180d, Asahi Linux 7.3.7).
#
# Extracts `/boot/vendorfw/firmware.cpio` into a tmpfs (or directory) at
# `/lib/firmware/vendor` during early boot (`Before=systemd-udevd.service
# sysinit.target`) without ever mutating `/boot/vendorfw/firmware.cpio`, and
# optionally applies the qualified Apple NVMe read-ahead (`4096 KiB`), `none`
# scheduler, `wbt_lat_usec=0`, and `nvme_apple.flush_interval=0` policy.
#
# Pure Nickel + Nushell only (zero `.sh`/`.py` or POSIX shell scripts).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_safe_abs_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[A-Za-z0-9._/@:+-]+$" v
    && !(credentials.has_path_traversal v)
  in
  let is_non_store_abs_path = fun v =>
    is_safe_abs_path v
    && !(std.string.is_match "^/nix/store(/|$)" v)
  in
  let is_safe_target_dir = fun v =>
    is_non_store_abs_path v
    && v != "/"
    && v != "/boot"
    && !(std.string.is_match "^/boot/" v)
  in
  let is_dev_path = fun v =>
    is_safe_abs_path v
    && std.string.is_match "^/dev/[A-Za-z0-9._/@:+-]+$" v
  in
  let scheduler_name = fun raw =>
    let s = if std.is_enum raw then std.to_string raw else raw in
    if s == "mq_deadline" then "mq-deadline" else s
  in
  let is_valid_scheduler = fun raw =>
    (std.is_enum raw || std.is_string raw)
    && std.array.elem (scheduler_name raw) ["none", "mq-deadline", "kyber", "bfq"]
  in
  let _validate_settings_impl = fun cfg =>
    if !(is_non_store_abs_path cfg.cpio_path) then
      'Error {
        message = "apple-silicon-vendorfw: cpio_path must be a non-store absolute path without '..'",
      }
    else if !(is_non_store_abs_path cfg.esp_mount_point) || cfg.esp_mount_point == "/" then
      'Error {
        message = "apple-silicon-vendorfw: esp_mount_point must be a non-root absolute path without '..'",
      }
    else if !(is_safe_target_dir cfg.target_dir) then
      'Error {
        message = "apple-silicon-vendorfw: target_dir must be a non-root, non-/boot, non-/nix/store absolute path without '..'",
      }
    else if cfg.nvme_tuning_enable && !(is_dev_path cfg.nvme_device_path) then
      'Error {
        message = "apple-silicon-vendorfw: nvme_device_path must be an absolute /dev/... path without '..'",
      }
    else if cfg.nvme_tuning_enable && (!(std.is_number cfg.nvme_read_ahead_kib) || cfg.nvme_read_ahead_kib <= 0) then
      'Error {
        message = "apple-silicon-vendorfw: nvme_read_ahead_kib must be a positive integer",
      }
    else if cfg.nvme_tuning_enable && !(is_valid_scheduler cfg.nvme_scheduler) then
      'Error {
        message = "apple-silicon-vendorfw: nvme_scheduler must be one of none, mq-deadline, kyber, bfq",
      }
    else if !(std.is_number cfg.nvme_wbt_lat_usec) || cfg.nvme_wbt_lat_usec < 0 then
      'Error {
        message = "apple-silicon-vendorfw: nvme_wbt_lat_usec must be a non-negative integer",
      }
    else if !(std.is_number cfg.nvme_flush_interval) || cfg.nvme_flush_interval < 0 then
      'Error {
        message = "apple-silicon-vendorfw: nvme_flush_interval must be a non-negative integer",
      }
    else
      'Ok
  in
  let SafeNonStorePath =
    std.contract.custom (fun label v =>
      if is_non_store_abs_path v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected a non-/nix/store absolute path without '..'"
        |> std.contract.blame
    )
  in
  let SafeTargetDir =
    std.contract.custom (fun label v =>
      if is_safe_target_dir v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected a non-root, non-/boot, non-/nix/store absolute directory path without '..'"
        |> std.contract.blame
    )
  in
  let DevPath =
    std.contract.custom (fun label v =>
      if is_dev_path v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected an absolute /dev/... path without '..'"
        |> std.contract.blame
    )
  in
  let IoScheduler =
    std.contract.custom (fun label v =>
      if is_valid_scheduler v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected IO scheduler: none, mq_deadline/mq-deadline, kyber, or bfq"
        |> std.contract.blame
    )
  in
  let render_extract_script = fun p cfg =>
    m%"
      #!%{p.nushell}/bin/nu
      # Early-boot Apple Silicon vendor firmware extractor.
      # Verifies the immutable ESP archive at %{cfg.cpio_path} and extracts it
      # into %{cfg.target_dir} without ever mutating the source archive.

      let cpio_path = %{nu_quote cfg.cpio_path}
      let target_dir = %{nu_quote cfg.target_dir}
      let use_tmpfs = %{if cfg.use_tmpfs then "true" else "false"}
      let extra_fw_dir = %{nu_quote "%{p.firmware}/lib/firmware"}
      let merge_store_firmware = %{if cfg.merge_store_firmware then "true" else "false"}
      let reprobe_devices = %{if cfg.reprobe_devices then "true" else "false"}

      if not ($cpio_path | path exists) {
        error make { msg: $"apple-silicon-vendorfw: missing firmware archive ($cpio_path)" }
      }
      if ($cpio_path | path type) != "file" {
        error make { msg: $"apple-silicon-vendorfw: expected regular file at ($cpio_path)" }
      }
      let archive_size = (ls $cpio_path | first | get size)
      if $archive_size == 0b {
        error make { msg: $"apple-silicon-vendorfw: empty firmware archive ($cpio_path)" }
      }

      # Verify archive readability before touching the destination tree.
      let list_check = (
        do { ^%{p.cpio}/bin/cpio -t --quiet -F $cpio_path } | complete
      )
      if $list_check.exit_code != 0 {
        error make { msg: $"apple-silicon-vendorfw: failed to read cpio archive ($cpio_path): ($list_check.stderr | str trim)" }
      }

      mkdir $target_dir

      let manifest_path = ($target_dir | path join ".vendorfw.manifest")
      let findmnt_res = (
        do { ^%{p."util-linux-bin"}/bin/findmnt -n -o FSTYPE --mountpoint $target_dir } | complete
      )
      let is_tmpfs_mounted = ($findmnt_res.exit_code == 0) and (($findmnt_res.stdout | str trim) == "tmpfs")

      # Idempotent exit when firmware has already been staged (e.g. initrd or reload).
      if ($manifest_path | path exists) and ((not $use_tmpfs) or $is_tmpfs_mounted) {
        exit 0
      }

      if $use_tmpfs and (not $is_tmpfs_mounted) {
        let mount_res = (
          do { ^%{p."util-linux-mount"}/bin/mount -t tmpfs -o mode=0755,nosuid,nodev,noexec vendorfw $target_dir } | complete
        )
        if $mount_res.exit_code != 0 {
          error make { msg: $"apple-silicon-vendorfw: failed to mount tmpfs on ($target_dir): ($mount_res.stderr | str trim)" }
        }
      }

      let stage_dir = ($target_dir | path join ".vendorfw-extract")
      if ($stage_dir | path exists) {
        rm -rf $stage_dir
      }
      mkdir $stage_dir

      let extract_res = (
        do { ^%{p.cpio}/bin/cpio -id --no-absolute-filenames --quiet -D $stage_dir -F $cpio_path } | complete
      )
      if $extract_res.exit_code != 0 {
        rm -rf $stage_dir
        error make { msg: $"apple-silicon-vendorfw: cpio extraction failed: ($extract_res.stderr | str trim)" }
      }

      # Asahi firmware.cpio stores entries under a top-level `vendorfw/` directory.
      let nested_root = ($stage_dir | path join "vendorfw")
      let source_root = if ($nested_root | path exists) and (($nested_root | path type) == "dir") {
        $nested_root
      } else {
        $stage_dir
      }

      let entries = (ls -a $source_root)
      if ($entries | is-empty) {
        rm -rf $stage_dir
        error make { msg: $"apple-silicon-vendorfw: extracted archive ($cpio_path) contained no entries" }
      }

      for entry in $entries {
        let base = ($entry.name | path basename)
        let dest = ($target_dir | path join $base)
        if ($dest | path exists) {
          rm -rf $dest
        }
        ^%{p.coreutils}/bin/mv -f $entry.name $dest
      }

      rm -rf $stage_dir

      # Merge Nix store firmware (avd-fw, wireless-regdb, rtl_nic) into target_dir
      # without clobbering sibling files extracted from firmware.cpio (e.g. apple/isp_*.dat).
      if $merge_store_firmware and ($extra_fw_dir | path exists) {
        for entry in (ls -a $extra_fw_dir) {
          let base = ($entry.name | path basename)
          let dest = ($target_dir | path join $base)
          let src_resolved = (^%{p.coreutils}/bin/readlink -e $entry.name | str trim)
          if ($src_resolved | path type) == "dir" and ($dest | path exists) and (($dest | path type) == "dir") {
            for sub in (ls -a $src_resolved) {
              let sub_base = ($sub.name | path basename)
              let sub_dest = ($dest | path join $sub_base)
              ^%{p.coreutils}/bin/ln -sfn $sub.name $sub_dest
            }
          } else {
            ^%{p.coreutils}/bin/ln -sfn $entry.name $dest
          }
        }
      }

      $"($cpio_path)\n" | save -f $manifest_path

      # Re-probe unbound Apple Silicon hardware whose early boot probe ran before
      # /boot was mounted (ASMedia xHCI USB3/USB4, Broadcom Wi-Fi, and dual AVD decoders).
      if $reprobe_devices {
        if ("/sys/bus/pci/drivers_probe" | path exists) {
          for dev_dir in (glob /sys/bus/pci/devices/*) {
            let drv_link = ($dev_dir | path join "driver")
            if not ($drv_link | path exists) {
              let ven_file = ($dev_dir | path join "vendor")
              let dev_file = ($dev_dir | path join "device")
              let cls_file = ($dev_dir | path join "class")
              if ($ven_file | path exists) and ($dev_file | path exists) and ($cls_file | path exists) {
                let ven = (open --raw $ven_file | str trim)
                let dev = (open --raw $dev_file | str trim)
                let cls = (open --raw $cls_file | str trim)
                let is_asmedia_xhci = ($ven == "0x1b21") and ($cls == "0x0c0330")
                let is_brcm_wifi = ($ven == "0x14e4") and (($dev == "0x4434") or ($dev == "0x4433") or ($dev == "0x4425"))
                if $is_asmedia_xhci or $is_brcm_wifi {
                  let bus_id = ($dev_dir | path basename)
                  try { $"($bus_id)\n" | save -f /sys/bus/pci/drivers_probe }
                }
              }
            }
          }
        }
        if ("/sys/bus/platform/drivers_probe" | path exists) {
          for avd_dir in (glob /sys/bus/platform/devices/*.avd) {
            let drv_link = ($avd_dir | path join "driver")
            if not ($drv_link | path exists) {
              let dev_name = ($avd_dir | path basename)
              try { $"($dev_name)\n" | save -f /sys/bus/platform/drivers_probe }
            }
          }
        }
      }
    "%
  in
  let render_nvme_script = fun p cfg =>
    let sched = scheduler_name cfg.nvme_scheduler in
    m%"
      #!%{p.nushell}/bin/nu
      # Apply qualified Apple NVMe read-ahead and block queue policy.
      # Validates that the target block device is driven by `nvme-apple` before
      # writing sysfs queue knobs.

      let nvme_dev_path = %{nu_quote cfg.nvme_device_path}
      let read_ahead_kib = %{nu_quote (std.to_string cfg.nvme_read_ahead_kib)}
      let scheduler = %{nu_quote sched}
      let wbt_lat_usec = %{nu_quote (std.to_string cfg.nvme_wbt_lat_usec)}

      if not ($nvme_dev_path | path exists) {
        error make { msg: $"apple-silicon-nvme-tuning: missing NVMe device path ($nvme_dev_path)" }
      }

      let resolved = (^%{p.coreutils}/bin/readlink -e $nvme_dev_path | str trim)
      let disk = ($resolved | path basename)
      if not ($disk =~ '^nvme[0-9]+n[0-9]+$') {
        error make { msg: $"apple-silicon-nvme-tuning: unexpected NVMe block device '($disk)' from ($nvme_dev_path)" }
      }

      let block_dir = $"/sys/class/block/($disk)"
      let driver_link = ($block_dir | path join "device" "device" "driver")
      let driver_path = (^%{p.coreutils}/bin/readlink -e $driver_link | str trim)
      if $driver_path != "/sys/bus/platform/drivers/nvme-apple" {
        error make { msg: $"apple-silicon-nvme-tuning: ($disk) is driven by ($driver_path), not nvme-apple" }
      }

      let queue_dir = ($block_dir | path join "queue")
      let ra_file = ($queue_dir | path join "read_ahead_kb")
      let sched_file = ($queue_dir | path join "scheduler")
      let wbt_file = ($queue_dir | path join "wbt_lat_usec")
      let rqa_file = ($queue_dir | path join "rq_affinity")
      let iostats_file = ($queue_dir | path join "iostats")
      let rq_affinity = %{nu_quote (std.to_string cfg.nvme_rq_affinity)}
      let iostats = %{nu_quote (std.to_string cfg.nvme_iostats)}

      $"($read_ahead_kib)\n" | save -f $ra_file
      let observed_ra = (open --raw $ra_file | str trim)
      if $observed_ra != $read_ahead_kib {
        error make { msg: $"apple-silicon-nvme-tuning: expected read_ahead_kb=($read_ahead_kib), got ($observed_ra)" }
      }

      $"($scheduler)\n" | save -f $sched_file
      let observed_sched = (open --raw $sched_file | str trim)
      if not ($observed_sched | str contains $"[($scheduler)]") {
        error make { msg: $"apple-silicon-nvme-tuning: expected scheduler [($scheduler)], got ($observed_sched)" }
      }

      if ($wbt_file | path exists) {
        $"($wbt_lat_usec)\n" | save -f $wbt_file
        let observed_wbt = (open --raw $wbt_file | str trim)
        if $observed_wbt != $wbt_lat_usec {
          error make { msg: $"apple-silicon-nvme-tuning: expected wbt_lat_usec=($wbt_lat_usec), got ($observed_wbt)" }
        }
      }

      if ($rqa_file | path exists) {
        $"($rq_affinity)\n" | save -f $rqa_file
      }

      if ($iostats_file | path exists) {
        $"($iostats)\n" | save -f $iostats_file
      }
    "%
  in
  let render_hw_perf_script = fun p cfg =>
    m%"
      #!%{p.nushell}/bin/nu
      # Apply verified Apple M2 Ultra hardware-performance tunings:
      #  1. Pin all cpufreq clusters (Avalanche P-cores 3.504 GHz + Blizzard E-cores 2.424 GHz) to performance governor.
      #  2. Enable 16 KiB-page Transparent Huge Pages (32 MiB THP) and low-overhead 189 GiB UMA VM sysctls.
      #  3. Pin AGX GPU mailbox IRQs (406408000.mbox*) and Apple NVMe IRQs onto dedicated Avalanche P-cores.

      let governor = %{nu_quote cfg.cpu_governor}
      let thp_mode = %{nu_quote cfg.thp_enabled}
      let swappiness = %{nu_quote (std.to_string cfg.vm_swappiness)}
      let vfs_pressure = %{nu_quote (std.to_string cfg.vm_vfs_cache_pressure)}
      let gpu_irq_cpus = %{nu_quote cfg.gpu_mbox_irq_cpus}
      let nvme_irq_cpus = %{nu_quote cfg.nvme_irq_cpus}
      let net_rmem_max = %{nu_quote (std.to_string cfg.net_rmem_max)}
      let net_wmem_max = %{nu_quote (std.to_string cfg.net_wmem_max)}
      let net_optmem_max = %{nu_quote (std.to_string cfg.net_optmem_max)}
      let net_dev_max_backlog = %{nu_quote (std.to_string cfg.net_dev_max_backlog)}
      let net_tcp_rmem = %{nu_quote cfg.net_tcp_rmem}
      let net_tcp_wmem = %{nu_quote cfg.net_tcp_wmem}
      let net_rps_ecore_mask = %{nu_quote cfg.net_rps_ecore_mask}

      for gov_file in (glob /sys/devices/system/cpu/cpufreq/policy*/scaling_governor) {
        try { $"($governor)\n" | save -f $gov_file }
      }

      if ("/sys/kernel/mm/transparent_hugepage/enabled" | path exists) {
        try { $"($thp_mode)\n" | save -f /sys/kernel/mm/transparent_hugepage/enabled }
      }
      if ("/sys/kernel/mm/transparent_hugepage/defrag" | path exists) {
        try { "defer+madvise\n" | save -f /sys/kernel/mm/transparent_hugepage/defrag }
      }
      if ("/proc/sys/vm/swappiness" | path exists) {
        try { $"($swappiness)\n" | save -f /proc/sys/vm/swappiness }
      }
      if ("/proc/sys/vm/vfs_cache_pressure" | path exists) {
        try { $"($vfs_pressure)\n" | save -f /proc/sys/vm/vfs_cache_pressure }
      }
      if ("/proc/sys/kernel/sched_autogroup_enabled" | path exists) {
        try { "0\n" | save -f /proc/sys/kernel/sched_autogroup_enabled }
      }

      # 10GbE / Tailscale / Iroh high-throughput socket buffers (host netns).
      if ("/proc/sys/net/core/rmem_max" | path exists) {
        try { $"($net_rmem_max)\n" | save -f /proc/sys/net/core/rmem_max }
      }
      if ("/proc/sys/net/core/wmem_max" | path exists) {
        try { $"($net_wmem_max)\n" | save -f /proc/sys/net/core/wmem_max }
      }
      if ("/proc/sys/net/core/optmem_max" | path exists) {
        try { $"($net_optmem_max)\n" | save -f /proc/sys/net/core/optmem_max }
      }
      if ("/proc/sys/net/core/netdev_max_backlog" | path exists) {
        try { $"($net_dev_max_backlog)\n" | save -f /proc/sys/net/core/netdev_max_backlog }
      }
      if ("/proc/sys/net/ipv4/tcp_rmem" | path exists) {
        try { $"($net_tcp_rmem)\n" | save -f /proc/sys/net/ipv4/tcp_rmem }
      }
      if ("/proc/sys/net/ipv4/tcp_wmem" | path exists) {
        try { $"($net_tcp_wmem)\n" | save -f /proc/sys/net/ipv4/tcp_wmem }
      }
      # Apple AIC2 hardware broadcasts external IRQs across all CPUs (effective_affinity_list=0-23);
      # steer NIC softirq TCP/IP processing (RPS/RFS + XPS) strictly onto Blizzard E-cores (00f00f).
      if ("/proc/sys/net/core/rps_sock_flow_entries" | path exists) {
        try { "32768\n" | save -f /proc/sys/net/core/rps_sock_flow_entries }
      }
      for iface in ["end0" "end1"] {
        for rxq in (glob $"/sys/class/net/($iface)/queues/rx-*") {
          let rps_f = ($rxq | path join "rps_cpus")
          let rfs_f = ($rxq | path join "rps_flow_cnt")
          if ($rps_f | path exists) {
            try { $"($net_rps_ecore_mask)\n" | save -f $rps_f }
          }
          if ($rfs_f | path exists) {
            try { "4096\n" | save -f $rfs_f }
          }
        }
        for txq in (glob $"/sys/class/net/($iface)/queues/tx-*") {
          let xps_f = ($txq | path join "xps_cpus")
          if ($xps_f | path exists) {
            try { $"($net_rps_ecore_mask)\n" | save -f $xps_f }
          }
        }
      }

      if ("/proc/interrupts" | path exists) {
        let ecore_list = [0 1 2 3 12 13 14 15]
        let ecore_range = "0-3,12-15"
        mut nic_idx = 0
        let lines = (open --raw /proc/interrupts | lines)
        for line in $lines {
          let trimmed = ($line | str trim)
          if ($trimmed =~ '^[0-9]+:') {
            let irq = ($trimmed | split row ":" | first | str trim)
            let aff_file = $"/proc/irq/($irq)/smp_affinity_list"
            if ($aff_file | path exists) {
              if ($trimmed | str contains "406408000.mbox") {
                try { $"($gpu_irq_cpus)\n" | save -f $aff_file }
              } else if ($trimmed | str contains "nvme-apple") {
                try { $"($nvme_irq_cpus)\n" | save -f $aff_file }
              } else if ($trimmed | str contains "end0") or ($trimmed | str contains "end1") {
                let cpu = ($ecore_list | get ($nic_idx mod ($ecore_list | length)))
                $nic_idx = ($nic_idx + 1)
                try { $"($cpu)\n" | save -f $aff_file }
              } else if ($trimmed | str contains "xhci_hcd") or ($trimmed | str contains "brcmfmac") or ($trimmed | str contains ".avd") {
                try { $"($ecore_range)\n" | save -f $aff_file }
              }
            }
          }
        }
      }
    "%
  in
  let host_impl = fun args =>
    let cfg = args.settings in
    let _validated =
      _validate_settings_impl cfg
      |> match {
        'Ok => true,
        'Error e => std.fail_with e.message,
      }
    in
    let p = args.package_paths in
    let extract_script = render_extract_script p cfg in
    let nvme_script = render_nvme_script p cfg in
    let hw_perf_script = render_hw_perf_script p cfg in
    let sched = scheduler_name cfg.nvme_scheduler in
    let kernel_params =
      (if cfg.set_firmware_class_path then ["firmware_class.path=%{cfg.target_dir}"] else [])
      @ (if cfg.nvme_tuning_enable then ["nvme_apple.flush_interval=%{std.to_string cfg.nvme_flush_interval}"] else [])
    in
    let vendorfw_unit = {
      "apple-silicon-vendorfw.service" = {
        sections = {
          Unit = {
            Description = "Extract Apple Silicon vendor firmware from ESP cpio archive",
            DefaultDependencies = "no",
            RequiresMountsFor = [cfg.esp_mount_point],
            # Must run AFTER systemd-udevd + local-fs.target so udev can populate
            # /dev/disk/by-uuid/* for /boot before boot.mount runs (ordering this
            # Before=systemd-udevd.service with RequiresMountsFor=/boot deadlocks).
            After = ["local-fs.target", "systemd-udevd.service", "systemd-udev-trigger.service"],
            Before = ["sysinit.target", "network-pre.target"],
            ConditionPathExists = cfg.cpio_path,
          },
          Service = {
            Type = "oneshot",
            RemainAfterExit = "yes",
            ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/apple-silicon-vendorfw/extract.nu",
            # IMPORTANT: Do NOT set PrivateTmp/PrivateNetwork/ProtectHome/ProtectKernel*/
            # ReadOnlyPaths here! In systemd 262, ANY of those (including PrivateNetwork=true,
            # which remounts /sys/class/net) spawns CLONE_NEWNS (MountFlags=slave), causing
            # `mount -t tmpfs vendorfw /lib/firmware/vendor` to vanish on oneshot exit.
            NoNewPrivileges = "true",
            LockPersonality = "true",
            RestrictRealtime = "true",
            RestrictSUIDSGID = "true",
            SystemCallArchitectures = "native",
            UMask = "0022",
          },
        },
        wanted_by = ["sysinit.target"],
      },
    }
    in
    let nvme_unit =
      if cfg.nvme_tuning_enable then
        {
          "apple-silicon-nvme-tuning.service" = {
            sections = {
              Unit = {
                Description = "Apply qualified read-ahead and queue policy to internal Apple NVMe",
                After = ["local-fs.target"],
                ConditionPathExists = cfg.nvme_device_path,
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/apple-silicon-vendorfw/nvme-tuning.nu",
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                PrivateNetwork = "true",
                ProtectHome = "true",
                ProtectClock = "true",
                ProtectHostname = "true",
                ProtectKernelLogs = "true",
                ProtectKernelModules = "true",
                ProtectControlGroups = "true",
                LockPersonality = "true",
                RestrictNamespaces = "true",
                RestrictRealtime = "true",
                RestrictSUIDSGID = "true",
                SystemCallArchitectures = "native",
                UMask = "0022",
              },
            },
            wanted_by = ["multi-user.target"],
          },
        }
      else
        {}
    in
    let hw_perf_unit =
      if cfg.hw_perf_enable then
        {
          "apple-silicon-hw-perf.service" = {
            sections = {
              Unit = {
                Description = "Apply Apple Silicon M2 Ultra CPU performance governor, 32 MiB THP, UMA VM, and P-core IRQ affinity",
                After = ["local-fs.target", "systemd-networkd.service", "irqbalance.service"],
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/apple-silicon-vendorfw/hw-perf.nu",
                # Runs in the host network namespace (no PrivateNetwork) so per-netns
                # net.ipv4.tcp_rmem/tcp_wmem tunings apply to the host stack.
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                ProtectHome = "true",
                ProtectClock = "true",
                ProtectHostname = "true",
                ProtectKernelLogs = "true",
                ProtectKernelModules = "true",
                ProtectControlGroups = "true",
                LockPersonality = "true",
                RestrictNamespaces = "true",
                RestrictRealtime = "true",
                RestrictSUIDSGID = "true",
                SystemCallArchitectures = "native",
                UMask = "0022",
              },
            },
            wanted_by = ["multi-user.target"],
          },
        }
      else
        {}
    in
    let emitted_udev_rules =
      if cfg.nvme_tuning_enable && cfg.nvme_udev_rule_enable then
        {
          "99-apple-nvme-tuning.rules" = m%"
            # Qualified read-ahead and queue tuning for internal Apple NVMe (nvme-apple).
            ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="nvme[0-9]*n1", DRIVERS=="nvme-apple", ATTR{queue/read_ahead_kb}="%{std.to_string cfg.nvme_read_ahead_kib}", ATTR{queue/scheduler}="%{sched}", ATTR{queue/wbt_lat_usec}="%{std.to_string cfg.nvme_wbt_lat_usec}", ATTR{queue/rq_affinity}="%{std.to_string cfg.nvme_rq_affinity}", ATTR{queue/iostats}="%{std.to_string cfg.nvme_iostats}"
          "%,
        }
      else
        {}
    in
    let emitted_files =
      {
        "apple-silicon-vendorfw/extract.nu" = {
          text = extract_script,
          mode = "0755",
        },
      }
      & (
        if cfg.nvme_tuning_enable then
          {
            "apple-silicon-vendorfw/nvme-tuning.nu" = {
              text = nvme_script,
              mode = "0755",
            },
          }
        else
          {}
      )
      & (
        if cfg.hw_perf_enable then
          {
            "apple-silicon-vendorfw/hw-perf.nu" = {
              text = hw_perf_script,
              mode = "0755",
            },
          }
        else
          {}
      )
    in
    let banmod_flags =
      cfg.irqbalance_banned_mods
      |> std.array.map (fun m => "--banmod=%{m}")
      |> std.string.join " "
    in
    let irqbalance_exec =
      if std.string.length banmod_flags > 0 then
        "%{p.irqbalance}/bin/irqbalance --journal %{banmod_flags}"
      else
        "%{p.irqbalance}/bin/irqbalance --journal"
    in
    let emitted_dropins =
      if cfg.hw_perf_enable then
        {
          "irqbalance.service" = {
            "10-apple-silicon-pcore-isolate.conf" = m%"
              [Service]
              Environment="IRQBALANCE_BANNED_CPULIST=%{cfg.irqbalance_banned_cpulist}"
              ExecStart=
              ExecStart=%{irqbalance_exec}
            "%,
          },
        }
      else
        {}
    in
    {
      output.host = {
        packages = [p.cpio, p.nushell],
        tmpfiles = ["d %{cfg.target_dir} 0755 root root -"],
        files = emitted_files,
        units = vendorfw_unit & nvme_unit & hw_perf_unit,
        dropins = emitted_dropins,
        udev_rules = emitted_udev_rules,
        kernel = {
          params = kernel_params,
        },
      },
    }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/apple-silicon-vendorfw",
        description = "Early-boot Asahi Apple Silicon vendor firmware extractor and internal Apple NVMe read-ahead/queue tuner for native OnixOS hosts.",
        categories = ["hardware", "firmware", "apple-silicon"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Native OnixOS systemd-host replacement for nixos-apple-silicon vendorfw mounting and machines/britton-mac-pro Apple NVMe tuning.",
          },
        ],
      },
      packages = [
        "coreutils",
        "cpio",
        "firmware",
        "irqbalance",
        "nushell",
        "util-linux-bin=util-linux.bin",
        "util-linux-mount=util-linux.mount",
      ],
      roles.host = {
        cpio_path
          | doc "Read-only path to the Asahi vendor firmware cpio archive on the ESP."
          | SafeNonStorePath
          | default
          = "/boot/vendorfw/firmware.cpio",
        esp_mount_point
          | doc "Mount point of the ESP partition holding vendorfw/firmware.cpio."
          | SafeNonStorePath
          | default
          = "/boot",
        target_dir
          | doc "Destination directory where vendor firmware is mounted and extracted."
          | SafeTargetDir
          | default
          = "/lib/firmware/vendor",
        use_tmpfs
          | doc "Mount a mode=0755,nosuid,nodev,noexec tmpfs at target_dir before extraction (matches Asahi Linux)."
          | Bool
          | default
          = true,
        set_firmware_class_path
          | doc "Append firmware_class.path=<target_dir> to kernel.params (leave false on linux-asahi kernels that search /lib/firmware/vendor natively alongside /run/current-system/firmware)."
          | Bool
          | default
          = false,
        merge_store_firmware
          | doc "Also symlink Nix store extra firmware (avd-fw, wireless-regdb, rtl_nic) into target_dir alongside extracted ESP vendorfw."
          | Bool
          | default
          = true,
        reprobe_devices
          | doc "Trigger kernel driver re-probe for unbound Apple Silicon hardware (ASMedia xHCI, Broadcom Wi-Fi, dual AVD) after staging firmware."
          | Bool
          | default
          = true,
        nvme_tuning_enable
          | doc "Enable internal Apple NVMe read-ahead, scheduler, WBT latency, and flush_interval tuning."
          | Bool
          | default
          = true,
        nvme_device_path
          | doc "Persistent /dev/disk/by-path/... path to the internal Apple NVMe namespace."
          | DevPath
          | default
          = "/dev/disk/by-path/platform-234bcc0000.nvme-nvme-1",
        nvme_read_ahead_kib
          | doc "Qualified read_ahead_kb value in KiB for the internal Apple NVMe."
          | onix.PositiveInteger
          | default
          = 4096,
        nvme_scheduler
          | doc "Block I/O scheduler for the internal Apple NVMe (none, mq_deadline, kyber, bfq)."
          | IoScheduler
          | default
          = 'none,
        nvme_wbt_lat_usec
          | doc "Writeback throttling latency target in microseconds (0 disables WBT)."
          | std.number.Nat
          | default
          = 0,
        nvme_flush_interval
          | doc "nvme_apple.flush_interval kernel parameter value."
          | std.number.Nat
          | default
          = 0,
        nvme_udev_rule_enable
          | doc "Also emit a udev rule applying the Apple NVMe queue attributes on hotplug/retrigger."
          | Bool
          | default
          = true,
        nvme_rq_affinity
          | doc "Block queue rq_affinity value (2 = strict submitting-CPU completion affinity)."
          | std.number.Nat
          | default
          = 2,
        nvme_iostats
          | doc "Block queue iostats accounting (0 disables per-I/O atomic stat overhead on internal Apple NVMe)."
          | std.number.Nat
          | default
          = 0,
        hw_perf_enable
          | doc "Enable Apple Silicon hardware-performance service (performance cpufreq governor, 32 MiB THP, UMA VM sysctls, and Avalanche P-core GPU/NVMe IRQ affinity)."
          | Bool
          | default
          = true,
        cpu_governor
          | doc "cpufreq scaling governor applied to all Apple Silicon clusters."
          | String
          | default
          = "performance",
        thp_enabled
          | doc "Transparent Huge Page mode for 16 KiB ARM64 pages (always/madvise/never)."
          | String
          | default
          = "always",
        vm_swappiness
          | doc "VM swappiness for high-memory UMA Apple Silicon hosts."
          | std.number.Nat
          | default
          = 1,
        vm_vfs_cache_pressure
          | doc "VFS inode/dentry cache reclaim pressure."
          | std.number.Nat
          | default
          = 50,
        gpu_mbox_irq_cpus
          | doc "CPU affinity list for AGX GPU mailbox IRQs (406408000.mbox*; Die-0 Avalanche P-cores 4-7)."
          | String
          | default
          = "4-7",
        nvme_irq_cpus
          | doc "CPU affinity list for internal Apple NVMe IRQ (nvme-apple; Die-0 Avalanche P-cores 8-11)."
          | String
          | default
          = "8-11",
        irqbalance_banned_cpulist
          | doc "CPU list banned from irqbalance migrations so Avalanche P-cores and AMX clusters stay IRQ-clean."
          | String
          | default
          = "4-11,16-23",
        irqbalance_banned_mods
          | doc "IRQ action names banned from irqbalance migrations so AGX GPU mailbox (4-7) and internal Apple NVMe (8-11) stay locked on their dedicated Die-0 Avalanche P-cores."
          | Array String
          | default
          = ["nvme-apple", "406408000.mbox-recv", "406408000.mbox-send"],
        net_rmem_max
          | doc "Socket receive buffer max bytes (64 MiB default for 10GbE / Tailscale / Iroh)."
          | std.number.Nat
          | default
          = 67108864,
        net_wmem_max
          | doc "Socket send buffer max bytes (64 MiB default for 10GbE / Tailscale / Iroh)."
          | std.number.Nat
          | default
          = 67108864,
        net_optmem_max
          | doc "Socket ancillary/option buffer max bytes (16 MiB default)."
          | std.number.Nat
          | default
          = 16777216,
        net_dev_max_backlog
          | doc "Netdev RX packet backlog queue depth (16384 default)."
          | std.number.Nat
          | default
          = 16384,
        net_tcp_rmem
          | doc "TCP receive buffer min/default/max bytes."
          | String
          | default
          = "16384 131072 67108864",
        net_tcp_wmem
          | doc "TCP send buffer min/default/max bytes."
          | String
          | default
          = "16384 131072 67108864",
        net_rps_ecore_mask
          | doc "Hex CPU bitmask for NIC RPS/XPS packet steering onto Blizzard E-cores (00f00f = CPUs 0-3,12-15 on M2 Ultra)."
          | String
          | default
          = "00f00f",
      },
    },

    impl = host_impl,

    tests | not_exported =
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        cpio = "/nix/store/00000000000000000000000000000000-cpio",
        firmware = "/nix/store/00000000000000000000000000000000-firmware",
        irqbalance = "/nix/store/00000000000000000000000000000000-irqbalance",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        "util-linux-bin" = "/nix/store/00000000000000000000000000000000-util-linux-bin",
        "util-linux-mount" = "/nix/store/00000000000000000000000000000000-util-linux-mount",
      }
      in
      let plain_cfg = {
        cpio_path = "/boot/vendorfw/firmware.cpio",
        esp_mount_point = "/boot",
        target_dir = "/lib/firmware/vendor",
        use_tmpfs = true,
        set_firmware_class_path = false,
        merge_store_firmware = true,
        reprobe_devices = true,
        nvme_tuning_enable = true,
        nvme_device_path = "/dev/disk/by-path/platform-234bcc0000.nvme-nvme-1",
        nvme_read_ahead_kib = 4096,
        nvme_scheduler = 'none,
        nvme_wbt_lat_usec = 0,
        nvme_flush_interval = 0,
        nvme_udev_rule_enable = true,
        nvme_rq_affinity = 2,
        nvme_iostats = 0,
        hw_perf_enable = true,
        cpu_governor = "performance",
        thp_enabled = "always",
        vm_swappiness = 1,
        vm_vfs_cache_pressure = 50,
        gpu_mbox_irq_cpus = "4-7",
        nvme_irq_cpus = "8-11",
        irqbalance_banned_cpulist = "4-11,16-23",
        irqbalance_banned_mods = ["nvme-apple", "406408000.mbox-recv", "406408000.mbox-send"],
        net_rmem_max = 67108864,
        net_wmem_max = 67108864,
        net_optmem_max = 16777216,
        net_dev_max_backlog = 16384,
        net_tcp_rmem = "16384 131072 67108864",
        net_tcp_wmem = "16384 131072 67108864",
        net_rps_ecore_mask = "00f00f",
      }
      in
      let run = fun overrides =>
        (
          host_impl (
            onix.testing.mock_args {
              service = "apple-silicon-vendorfw",
              role_name = 'host,
              instance_name = "apple-silicon-vendorfw",
              machine_name = "britton-mac-pro",
              settings = plain_cfg & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let mac_pro_out = run {} in
      let mac_pro = mac_pro_out.host in
      let fw_unit = mac_pro.units."apple-silicon-vendorfw.service" in
      let nvme_unit = mac_pro.units."apple-silicon-nvme-tuning.service" in
      let extract_nu = mac_pro.files."apple-silicon-vendorfw/extract.nu".text in
      let nvme_nu = mac_pro.files."apple-silicon-vendorfw/nvme-tuning.nu".text in
      let fw_class_out = (run { set_firmware_class_path | force = true, nvme_tuning_enable | force = false }).host in
      let all_file_keys = std.record.fields mac_pro.files in
      [
        # Positive: credential audit & pure Nushell (zero .sh/.py or POSIX shell)
        credentials.assert_no_dangling_credentials mac_pro_out,
        !(all_file_keys |> std.array.any (fun k => std.string.is_match "\\.(sh|py)$" k)),
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" extract_nu,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" nvme_nu,
        !(std.string.contains "/bin/sh" extract_nu),
        !(std.string.contains "/bin/bash" extract_nu),
        !(std.string.contains "/bin/sh" nvme_nu),
        !(std.string.contains "/bin/bash" nvme_nu),

        # Positive: early-boot vendorfw ordering (deadlock-free: after udevd + local-fs.target), host mount namespace (so tmpfs mount persists), and idempotent extraction + driver re-probe
        fw_unit.wanted_by == ["sysinit.target"],
        fw_unit.sections.Unit.DefaultDependencies == "no",
        fw_unit.sections.Unit.RequiresMountsFor == ["/boot"],
        std.array.elem "local-fs.target" fw_unit.sections.Unit.After,
        std.array.elem "systemd-udevd.service" fw_unit.sections.Unit.After,
        !(std.array.elem "systemd-udevd.service" fw_unit.sections.Unit.Before),
        std.array.elem "sysinit.target" fw_unit.sections.Unit.Before,
        fw_unit.sections.Unit.ConditionPathExists == "/boot/vendorfw/firmware.cpio",
        fw_unit.sections.Service.Type == "oneshot",
        fw_unit.sections.Service.RemainAfterExit == "yes",
        !(std.record.has_field "PrivateTmp" fw_unit.sections.Service),
        !(std.record.has_field "PrivateNetwork" fw_unit.sections.Service),
        !(std.record.has_field "ReadOnlyPaths" fw_unit.sections.Service),
        !(std.record.has_field "ProtectHome" fw_unit.sections.Service),
        fw_unit.sections.Service.ExecStart == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/apple-silicon-vendorfw/extract.nu",
        std.string.contains "cpio -id --no-absolute-filenames --quiet" extract_nu,
        std.string.contains ".vendorfw.manifest" extract_nu,
        std.string.contains "/sys/bus/pci/drivers_probe" extract_nu,
        std.string.contains "/sys/bus/platform/drivers_probe" extract_nu,
        std.string.contains "vendorfw" extract_nu,

        # Positive: Apple NVMe tuning unit, udev rule, hw-perf unit (with 64 MiB host netns buffers), and kernel parameter
        nvme_unit.wanted_by == ["multi-user.target"],
        nvme_unit.sections.Unit.ConditionPathExists == "/dev/disk/by-path/platform-234bcc0000.nvme-nvme-1",
        std.string.contains "/sys/bus/platform/drivers/nvme-apple" nvme_nu,
        std.string.contains "let read_ahead_kib = \"4096\"" nvme_nu,
        std.string.contains "ATTR{queue/read_ahead_kb}=\"4096\"" mac_pro.udev_rules."99-apple-nvme-tuning.rules",
        std.string.contains "ATTR{queue/scheduler}=\"none\"" mac_pro.udev_rules."99-apple-nvme-tuning.rules",
        std.string.contains "ATTR{queue/rq_affinity}=\"2\"" mac_pro.udev_rules."99-apple-nvme-tuning.rules",
        std.string.contains "ATTR{queue/iostats}=\"0\"" mac_pro.udev_rules."99-apple-nvme-tuning.rules",
        std.record.has_field "apple-silicon-hw-perf.service" mac_pro.units,
        std.array.elem "irqbalance.service" mac_pro.units."apple-silicon-hw-perf.service".sections.Unit.After,
        !(std.array.elem "multi-user.target" mac_pro.units."apple-silicon-hw-perf.service".sections.Unit.After),
        !(std.record.has_field "PrivateNetwork" mac_pro.units."apple-silicon-hw-perf.service".sections.Service),
        std.string.contains "406408000.mbox" mac_pro.files."apple-silicon-vendorfw/hw-perf.nu".text,
        std.string.contains "end0" mac_pro.files."apple-silicon-vendorfw/hw-perf.nu".text,
        std.string.contains "IRQBALANCE_BANNED_CPULIST=4-11,16-23" mac_pro.dropins."irqbalance.service"."10-apple-silicon-pcore-isolate.conf",
        std.string.contains "--banmod=nvme-apple" mac_pro.dropins."irqbalance.service"."10-apple-silicon-pcore-isolate.conf",
        std.string.contains "--banmod=406408000.mbox-recv" mac_pro.dropins."irqbalance.service"."10-apple-silicon-pcore-isolate.conf",
        std.string.contains "--banmod=406408000.mbox-send" mac_pro.dropins."irqbalance.service"."10-apple-silicon-pcore-isolate.conf",
        std.string.contains "let governor = \"performance\"" mac_pro.files."apple-silicon-vendorfw/hw-perf.nu".text,
        std.string.contains "/proc/sys/net/core/rmem_max" mac_pro.files."apple-silicon-vendorfw/hw-perf.nu".text,
        std.string.contains "rps_sock_flow_entries" mac_pro.files."apple-silicon-vendorfw/hw-perf.nu".text,
        std.string.contains "00f00f" mac_pro.files."apple-silicon-vendorfw/hw-perf.nu".text,
        std.string.contains "67108864" mac_pro.files."apple-silicon-vendorfw/hw-perf.nu".text,
        mac_pro.kernel.params == ["nvme_apple.flush_interval=0"],

        # Positive: optional firmware_class.path + disabling NVMe tuning
        fw_class_out.kernel.params == ["firmware_class.path=/lib/firmware/vendor"],
        !(std.record.has_field "apple-silicon-nvme-tuning.service" fw_class_out.units),
        fw_class_out.udev_rules == {},

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cpio_path | force = "/nix/store/abc-fw/firmware.cpio" }))
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cpio_path | force = "/boot/../etc/passwd" }))
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { target_dir | force = "/boot/vendorfw" }))
          "non-/boot",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { target_dir | force = "/" }))
          "non-root",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { nvme_device_path | force = "/tmp/fake" }))
          "/dev/...",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { nvme_read_ahead_kib | force = 0 }))
          "positive integer",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { nvme_scheduler | force = "invalid" }))
          "nvme_scheduler",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
