# Native Zero-Nix OnixOS `systemd-host` Aspen3 Hardware & Workstation module.
#
# Encodes the Strix Halo / ASUS ROG Flow Z13 (GZ302EAC) workstation units,
# udev rules, and Iroh remote-access hooks matching:
#   - `machines/aspen3/configuration.nix` (`amdxdna` NPU udev + 256 MiB memlock
#     limit, USB4 PCIe rescan, c0sd SD controller sysfs permissions, lid switch
#     external-power policy, ASUS mic-mute hwdb, detachable cover touchpad rule,
#     ELAN9008 touchscreen wake)
#   - `machines/aspen3/optional-usb-nvme.nix` (`/mnt/usb4-nvme` static `nofail`
#     mount + optional on-demand automount unit for `disk-main-framework-root`)
#   - `machines/aspen3/power-profile.nix` (udev + pure-Nushell power-profiles-daemon
#     selector for AC + USB4 dock state)
#   - `machines/aspen3/tablet-mode.nix` (udev + pure-Nushell detachable keyboard
#     cover detector + user-session OSK sync units)
#   - `inventory/tags/common/herdr-iroh-nixos.nix` & `modules/iroh-ssh/`
#     (`herdr-iroh.service` and `iroh-ssh.service`)
#
# Zero Nix packages and zero POSIX shell scripts (pure Nickel + Nushell only).
fun onix =>
  let is_unix_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_safe_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r\\t '\"]+$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_hex4 = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{4}$" v
  in
  let is_lower_hex64 = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{64}$" v
  in
  let is_peer_name = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9._-]{1,64}$" v
  in
  let is_valid_uid = fun v =>
    std.is_number v && v % 1 == 0 && v >= 1 && v <= 65534
  in
  let is_valid_memlock_mib = fun v =>
    std.is_number v && v % 1 == 0 && v >= 64 && v <= 65536
  in
  let is_valid_port = fun v =>
    std.is_number v && v % 1 == 0 && v >= 1 && v <= 65535
  in
  let valid_fs_types = ["ext4", "xfs", "btrfs", "zfs"] in
  let is_valid_fs_type = fun v => std.is_string v && std.array.elem v valid_fs_types in

  let SafeAbsolutePath = std.contract.from_predicate is_safe_absolute_path in
  let Hex4 = std.contract.from_predicate is_hex4 in
  let LowerHex64 = std.contract.from_predicate is_lower_hex64 in
  let PeerName = std.contract.from_predicate is_peer_name in
  let UserUid = std.contract.from_predicate is_valid_uid in
  let MemlockMib = std.contract.from_predicate is_valid_memlock_mib in
  let FsType = std.contract.from_predicate is_valid_fs_type in

  let HerdrPeer = {
    name | PeerName,
    endpoint_id | LowerHex64,
    methods | onix.NonEmptyString | default = "full",
  }
  in

  let toml_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let strip_leading_zero = fun hex =>
    if std.string.length hex > 1 && std.string.substring 0 1 hex == "0" then
      std.string.substring 1 (std.string.length hex) hex
    else
      hex
  in
  # Escape an absolute mount path to a systemd mount unit stem (e.g. /mnt/usb4-nvme -> mnt-usb4\x2dnvme).
  let systemd_mount_stem = fun path =>
    let trimmed =
      if std.string.substring 0 1 path == "/" then
        std.string.substring 1 (std.string.length path) path
      else
        path
    in
    trimmed
    |> std.string.replace "-" "\\x2d"
    |> std.string.replace "/" "-"
  in

  let _validate_settings_impl = fun cfg =>
    let bad_peers =
      cfg.herdr_iroh_allowed_peers
      |> std.array.filter (fun peer =>
        !(is_peer_name peer.name)
        || !(is_lower_hex64 peer.endpoint_id)
        || !(std.is_string peer.methods && std.string.length peer.methods > 0)
      )
    in
    if !(is_unix_name cfg.user) then
      'Error { message = "aspen3-hardware: user must be a valid Unix account name" }
    else if !(is_valid_uid cfg.user_uid) then
      'Error { message = "aspen3-hardware: user_uid must be an integer in 1..=65534" }
    else if !(is_valid_memlock_mib cfg.amdxdna_memlock_mib) then
      'Error { message = "aspen3-hardware: amdxdna_memlock_mib must be an integer in 64..=65536" }
    else if !(is_safe_absolute_path cfg.usb_nvme_mount_point) then
      'Error { message = "aspen3-hardware: usb_nvme_mount_point must be a clean non-root absolute path without '..'" }
    else if !(is_safe_absolute_path cfg.usb_nvme_device) then
      'Error { message = "aspen3-hardware: usb_nvme_device must be a clean non-root absolute path without '..'" }
    else if !(is_valid_fs_type cfg.usb_nvme_fs_type) then
      'Error { message = "aspen3-hardware: usb_nvme_fs_type must be one of ext4, xfs, btrfs, zfs" }
    else if !(is_hex4 cfg.cover_vendor_id) then
      'Error { message = "aspen3-hardware: cover_vendor_id must be 4 lowercase hex digits" }
    else if !(is_hex4 cfg.cover_product_id) then
      'Error { message = "aspen3-hardware: cover_product_id must be 4 lowercase hex digits" }
    else if !(is_valid_port cfg.iroh_ssh_port) then
      'Error { message = "aspen3-hardware: iroh_ssh_port must be in 1..=65535" }
    else if std.array.length bad_peers > 0 then
      'Error { message = "aspen3-hardware: herdr_iroh_allowed_peers must have valid peer names and 64-char lowercase hex endpoint_ids" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/aspen3-hardware",
        description = "Native zero-Nix OnixOS hardware & remote-access module for Aspen3 (Strix Halo GZ302EAC): amdxdna NPU udev + 256 MiB memlock, optional /mnt/usb4-nvme mount/automount, AC/USB4 power-profile, detachable-cover tablet-mode, herdr-iroh, and iroh-ssh.",
        categories = ["hardware", "workstation", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS udev rules, systemd units, pure-Nushell hardware controllers, optional USB4 NVMe mount/automount, and herdr-iroh/iroh-ssh services for aspen3.",
          },
        ],
      },
      packages = [
        "b3sum",
        "bitwarden-desktop",
        "brightnessctl",
        "cargo-nextest",
        "cargo-sweep",
        "coreutils",
        "curl",
        "diffutils",
        "gh",
        "herdr",
        "herdr-iroh",
        "iroh-ssh",
        "nushell",
        "openssh",
        "patchelf",
        "power-profiles-daemon",
        "socat",
        "systemd",
      ],
      roles.host =
        {
          user
            | doc "Primary workstation user owning NPU memlock limits, c0sd group, and herdr-iroh socket."
            | onix.UnixName
            | default
            = "brittonr",
          user_uid
            | doc "Numeric UID of user (used for user@<uid>.service memlock drop-in and herdr-iroh XDG_RUNTIME_DIR)."
            | UserUid
            | default
            = 1555,
          amdxdna_memlock_mib
            | doc "Locked memory limit in MiB for the Strix Halo amdxdna NPU runtime (default 256 MiB)."
            | MemlockMib
            | default
            = 256,
          usb_nvme_enable
            | doc "Emit optional nofail mount (and optional automount) units for the external USB4 NVMe."
            | Bool
            | default
            = true,
          usb_nvme_mount_point
            | doc "Mount point for the optional external USB4 NVMe."
            | SafeAbsolutePath
            | default
            = "/mnt/usb4-nvme",
          usb_nvme_device
            | doc "Block device path for the optional external USB4 NVMe (partlabel or UUID)."
            | SafeAbsolutePath
            | default
            = "/dev/disk/by-partlabel/disk-main-framework-root",
          usb_nvme_fs_type
            | doc "Filesystem type of the optional external USB4 NVMe."
            | FsType
            | default
            = "ext4",
          usb_nvme_automount
            | doc "Emit an on-demand systemd .automount unit alongside the nofail .mount unit."
            | Bool
            | default
            = true,
          cover_vendor_id
            | doc "USB vendor ID (4 lowercase hex digits) of the detachable keyboard cover."
            | Hex4
            | default
            = "0b05",
          cover_product_id
            | doc "USB product ID (4 lowercase hex digits) of the detachable keyboard cover."
            | Hex4
            | default
            = "1a30",
          herdr_iroh_enable
            | doc "Run herdr-iroh.service relaying the user's herdr socket over Iroh."
            | Bool
            | default
            = true,
          herdr_iroh_allowed_peers
            | doc "Authorized Iroh EndpointIds permitted to dial herdr-iroh."
            | Array HerdrPeer
            | default
            = [
              {
                name = "britton-grok",
                endpoint_id = "8f9a3e1c7b464c60cce5bccf653b043ff444c2fa524828a2f7a66d0495153311",
                methods = "full",
              },
            ],
          iroh_ssh_enable
            | doc "Run iroh-ssh.service forwarding incoming Iroh SSH connections to local sshd."
            | Bool
            | default
            = true,
          iroh_ssh_port
            | doc "Local sshd TCP port that iroh-ssh forwards incoming connections to."
            | onix.Port
            | default
            = 22,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let uid_str = std.to_string cfg.user_uid in
      let memlock_kib = std.to_string (cfg.amdxdna_memlock_mib * 1024) in
      let memlock_bytes = std.to_string (cfg.amdxdna_memlock_mib * 1024 * 1024) in
      let cover_product_env = "%{strip_leading_zero cfg.cover_vendor_id}/%{cfg.cover_product_id}/*" in
      let mount_stem = systemd_mount_stem cfg.usb_nvme_mount_point in
      let mount_unit_name = "%{mount_stem}.mount" in
      let automount_unit_name = "%{mount_stem}.automount" in

      let form_factor_helper = m%"
        def write_form_factor [sysfs: string, target_vendor: string, target_product: string, form_factor_file: string] {
          let external = (
            (glob $"($sysfs)/class/power_supply/*")
            | any {|supply|
                let type_path = ($supply | path join "type")
                let online_path = ($supply | path join "online")
                if ($type_path | path exists) and ($online_path | path exists) {
                  let kind = (open --raw $type_path | str trim)
                  let online = (try { open --raw $online_path | str trim } catch { "0" })
                  ($kind in ["Mains", "USB", "USB_C", "USB_PD"]) and ($online == "1")
                } else {
                  false
                }
              }
          )

          let docked = (
            (glob $"($sysfs)/bus/thunderbolt/devices/*-*")
            | any {|dev|
                let name = ($dev | path basename)
                if ($name | str contains ":") or ($name | str ends-with "-0") {
                  false
                } else {
                  let auth_path = ($dev | path join "authorized")
                  if ($auth_path | path exists) {
                    (try { open --raw $auth_path | str trim } catch { "0" }) == "1"
                  } else {
                    false
                  }
                }
              }
          )

          let cover_attached = (
            (glob $"($sysfs)/bus/usb/devices/*")
            | any {|dev|
                let v_path = ($dev | path join "idVendor")
                let p_path = ($dev | path join "idProduct")
                if ($v_path | path exists) and ($p_path | path exists) {
                  let v = (try { open --raw $v_path | str trim } catch { "" })
                  let p = (try { open --raw $p_path | str trim } catch { "" })
                  ($v == $target_vendor) and ($p == $target_product)
                } else {
                  false
                }
              }
          )

          let ff_mode = if $docked {
            "docked"
          } else if $cover_attached {
            "laptop"
          } else {
            "tablet"
          }
          let power_source = if $external { "ac" } else { "battery" }
          let recommended_scale = if $ff_mode == "tablet" {
            1.5
          } else if $ff_mode == "docked" {
            1.0
          } else {
            1.25
          }
          let recommended_density = if $ff_mode == "tablet" {
            "touch"
          } else if $ff_mode == "docked" {
            "studio"
          } else {
            "compact"
          }
          let osk_enabled = ($ff_mode == "tablet")

          let doc = {
            schema: "onix.hw.form-factor.v1"
            mode: $ff_mode
            power_source: $power_source
            recommended_scale: $recommended_scale
            recommended_density: $recommended_density
            osk_enabled: $osk_enabled
          }

          mkdir ($form_factor_file | path dirname)
          let tmp_file = $"($form_factor_file).tmp.($nu.pid)"
          ($doc | to json --indent 2) + "\n" | save --force $tmp_file
          let chmod_res = (^%{p.coreutils}/bin/chmod 0644 -- $tmp_file | complete)
          if $chmod_res.exit_code != 0 {
            try { rm -f $tmp_file }
            print -e $"warning: chmod 0644 failed on ($tmp_file): ($chmod_res.stderr | str trim)"
          } else {
            ^%{p.coreutils}/bin/mv -Tf -- $tmp_file $form_factor_file
          }
        }
      "%
      in

      let power_profile_script =
        "#!%{p.nushell}/bin/nu\n"
        ++ form_factor_helper
        ++ "\n"
        ++ m%"
          # Select power-profiles-daemon mode from AC power and USB4 dock state,
          # and atomically publish /run/onix-hw/form-factor.json.
          let sysfs = ($env.ASPEN3_POWER_SYSFS? | default "/sys")
          let state_file = ($env.ASPEN3_POWER_STATE? | default "/run/aspen3-power-profile/last")
          let form_factor_file = ($env.ONIX_HW_FORM_FACTOR? | default "/run/onix-hw/form-factor.json")
          let target_vendor = %{nu_quote cfg.cover_vendor_id}
          let target_product = %{nu_quote cfg.cover_product_id}

          write_form_factor $sysfs $target_vendor $target_product $form_factor_file

          let external = (
            (glob $"($sysfs)/class/power_supply/*")
            | any {|supply|
                let type_path = ($supply | path join "type")
                let online_path = ($supply | path join "online")
                if ($type_path | path exists) and ($online_path | path exists) {
                  let kind = (open --raw $type_path | str trim)
                  let online = (try { open --raw $online_path | str trim } catch { "0" })
                  ($kind in ["Mains", "USB", "USB_C", "USB_PD"]) and ($online == "1")
                } else {
                  false
                }
              }
          )

          let docked = (
            (glob $"($sysfs)/bus/thunderbolt/devices/*-*")
            | any {|dev|
                let name = ($dev | path basename)
                if ($name | str contains ":") or ($name | str ends-with "-0") {
                  false
                } else {
                  let auth_path = ($dev | path join "authorized")
                  if ($auth_path | path exists) {
                    (try { open --raw $auth_path | str trim } catch { "0" }) == "1"
                  } else {
                    false
                  }
                }
              }
          )

          let profile = if $external and $docked {
            "performance"
          } else if $external or $docked {
            "balanced"
          } else {
            "power-saver"
          }

          let ext_num = if $external { 1 } else { 0 }
          let dock_num = if $docked { 1 } else { 0 }
          let source_state = $"external=($ext_num) docked=($dock_num) profile=($profile)"

          if ($state_file | path exists) and ((open --raw $state_file | str trim) == $source_state) {
            print $"unchanged: ($source_state)"
            exit 0
          }

          let list_out = (^%{p."power-profiles-daemon"}/bin/powerprofilesctl list | complete)
          if $list_out.exit_code != 0 or ($list_out.stdout | str trim | is-empty) or (not ($list_out.stdout | str contains $"($profile):")) {
            print $"skipped: power-profiles-daemon has no profile '($profile)'"
            exit 0
          }

          ^%{p."power-profiles-daemon"}/bin/powerprofilesctl set $profile
          mkdir ($state_file | path dirname)
          $"($source_state)\n" | save --force $state_file
          print $"applied: ($source_state)"
        "%
      in

      let tablet_mode_script =
        "#!%{p.nushell}/bin/nu\n"
        ++ form_factor_helper
        ++ "\n"
        ++ m%"
          # Record whether the detachable keyboard cover (USB %{cfg.cover_vendor_id}:%{cfg.cover_product_id}) is attached,
          # and atomically publish /run/onix-hw/form-factor.json.
          let sysfs = ($env.ASPEN3_TABLET_SYSFS? | default "/sys")
          let state_file = ($env.ASPEN3_TABLET_STATE? | default "/run/aspen3-tablet-mode/state")
          let form_factor_file = ($env.ONIX_HW_FORM_FACTOR? | default "/run/onix-hw/form-factor.json")
          let target_vendor = %{nu_quote cfg.cover_vendor_id}
          let target_product = %{nu_quote cfg.cover_product_id}

          write_form_factor $sysfs $target_vendor $target_product $form_factor_file

          let attached = (
            (glob $"($sysfs)/bus/usb/devices/*")
            | any {|dev|
                let v_path = ($dev | path join "idVendor")
                let p_path = ($dev | path join "idProduct")
                if ($v_path | path exists) and ($p_path | path exists) {
                  let v = (try { open --raw $v_path | str trim } catch { "" })
                  let p = (try { open --raw $p_path | str trim } catch { "" })
                  ($v == $target_vendor) and ($p == $target_product)
                } else {
                  false
                }
              }
          )

          let mode = if $attached { "laptop" } else { "tablet" }
          if ($state_file | path exists) and ((open --raw $state_file | str trim) == $mode) {
            exit 0
          }

          mkdir ($state_file | path dirname)
          let tmp_file = $"($state_file).tmp.($nu.pid)"
          $"($mode)\n" | save --force $tmp_file
          let chmod_res = (^%{p.coreutils}/bin/chmod 0644 -- $tmp_file | complete)
          if $chmod_res.exit_code != 0 {
            try { rm -f $tmp_file }
            print -e $"warning: chmod 0644 failed on ($tmp_file): ($chmod_res.stderr | str trim)"
          } else {
            ^%{p.coreutils}/bin/mv -Tf -- $tmp_file $state_file
            print $"keyboard cover: ($mode) mode"
          }
        "%
      in

      let tablet_mode_sync_script = m%"
        #!%{p.nushell}/bin/nu
        # Start or stop onix-osk.service in the active graphical user session.
        let active = (do -i { ^%{p.systemd}/bin/systemctl --user is-active --quiet graphical-session.target } | complete)
        if $active.exit_code != 0 {
          exit 0
        }
        let state_file = "/run/aspen3-tablet-mode/state"
        let mode = if ($state_file | path exists) {
          (open --raw $state_file | str trim)
        } else {
          "laptop"
        }
        if $mode == "tablet" {
          ^%{p.systemd}/bin/systemctl --user start onix-osk.service
        } else {
          ^%{p.systemd}/bin/systemctl --user stop onix-osk.service
        }
      "%
      in

      let usb4_rescan_script = m%"
        #!%{p.nushell}/bin/nu
        # Bounded PCIe bus rescan after USB4 DEG2 bridge authorization.
        sleep 2sec
        if ("/sys/bus/pci/rescan" | path exists) {
          "1\n" | save --force /sys/bus/pci/rescan
        }
      "%
      in

      let c0sd_perms_script = m%"
        #!%{p.nushell}/bin/nu
        # Grant c0sd group control over sdhci-pci bind/unbind sysfs entries.
        let bind_path = "/sys/bus/pci/drivers/sdhci-pci/bind"
        let unbind_path = "/sys/bus/pci/drivers/sdhci-pci/unbind"
        if ($bind_path | path exists) and ($unbind_path | path exists) {
          ^%{p.coreutils}/bin/chgrp c0sd $bind_path $unbind_path
          ^%{p.coreutils}/bin/chmod 0660 $bind_path $unbind_path
        }
      "%
      in

      let herdr_peer_blocks =
        cfg.herdr_iroh_allowed_peers
        |> std.array.map (fun peer =>
          m%"
            [peers.%{toml_quote peer.name}]
            endpoint_id = %{toml_quote peer.endpoint_id}
            methods = %{toml_quote peer.methods}
          "%
        )
        |> std.string.join "\n"
      in

      let herdr_iroh_toml =
        m%"
          relays = true
          relay_timeout_ms = 900000
          gateway = true
          herdr_bin = %{toml_quote "%{p.herdr}/bin/herdr"}

        "%
        ++ herdr_peer_blocks
      in

      let nvme_units =
        if cfg.usb_nvme_enable then
          {
            "%{mount_unit_name}" = {
              sections = {
                Unit = {
                  Description = "Optional external USB4 NVMe (%{cfg.usb_nvme_mount_point})",
                },
                Mount = {
                  What = cfg.usb_nvme_device,
                  Where = cfg.usb_nvme_mount_point,
                  Type = cfg.usb_nvme_fs_type,
                  Options = "noauto,nofail,x-systemd.device-timeout=5s",
                },
              },
              wanted_by = [],
            },
          }
          & (
            if cfg.usb_nvme_automount then
              {
                "%{automount_unit_name}" = {
                  sections = {
                    Unit = {
                      Description = "On-demand automount for optional USB4 NVMe (%{cfg.usb_nvme_mount_point})",
                    },
                    Automount = {
                      Where = cfg.usb_nvme_mount_point,
                      TimeoutIdleSec = "300",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
              }
            else
              {}
          )
        else
          {}
      in

      let herdr_units =
        if cfg.herdr_iroh_enable then
          {
            "herdr-iroh.service" = {
              sections = {
                Unit = {
                  Description = "herdr API over iroh",
                  After = "network-online.target",
                  Wants = "network-online.target",
                },
                Service = {
                  Type = "simple",
                  User = cfg.user,
                  StateDirectory = "herdr-iroh",
                  StateDirectoryMode = "0700",
                  UMask = "0077",
                  Environment = [
                    "XDG_RUNTIME_DIR=/run/user/%{uid_str}",
                    "PATH=%{p.openssh}/bin:%{p.herdr}/bin:/run/current-system/sw/bin",
                  ],
                  ExecStart = "%{p."herdr-iroh"}/bin/herdr-iroh serve --config /etc/herdr-iroh/server.toml --state-dir /var/lib/herdr-iroh",
                  ExecReload = "%{p.coreutils}/bin/kill -HUP $MAINPID",
                  Restart = "on-failure",
                  RestartSec = "3s",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ProtectClock = "true",
                  ProtectKernelTunables = "true",
                  ProtectKernelModules = "true",
                  ProtectControlGroups = "true",
                  RestrictSUIDSGID = "true",
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  LockPersonality = "true",
                  RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
                  SystemCallArchitectures = "native",
                  CapabilityBoundingSet = "",
                  AmbientCapabilities = "",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let iroh_ssh_units =
        if cfg.iroh_ssh_enable then
          {
            "iroh-ssh.service" = {
              sections = {
                Unit = {
                  Description = "iroh-ssh server",
                  After = ["network-online.target", "sshd.service"],
                  Wants = "network-online.target",
                },
                Service = {
                  Type = "simple",
                  User = "iroh-ssh",
                  Group = "iroh-ssh",
                  StateDirectory = "iroh-ssh",
                  Environment = "HOME=/var/lib/iroh-ssh",
                  ExecStart = "%{p."iroh-ssh"}/bin/iroh-ssh server --persist --ssh-port %{std.to_string cfg.iroh_ssh_port}",
                  Restart = "on-failure",
                  RestartSec = "10s",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  NoNewPrivileges = "true",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      {
        output.host =
          {
            packages =
              [
                p."power-profiles-daemon",
                p.herdr,
                p.socat,
                p.diffutils,
                p.curl,
                p.gh,
                p.brightnessctl,
                p."bitwarden-desktop",
                p."cargo-nextest",
                p."cargo-sweep",
                p.patchelf,
                p.b3sum,
              ]
              @ (if cfg.herdr_iroh_enable then [p."herdr-iroh"] else [])
              @ (if cfg.iroh_ssh_enable then [p."iroh-ssh"] else []),
            dbus_packages = [p."power-profiles-daemon"],
            kernel = {
              modules = ["amdxdna", "kvm-amd"],
              params = [
                "pci=realloc=on,hpmmioprefsize=1G",
                "mem_sleep_default=s2idle",
              ],
            },
            groups =
              {
                c0sd = { members = [cfg.user] },
                dialout = { gid = 27 },
              }
              & (if cfg.iroh_ssh_enable then { "iroh-ssh" = {} } else {}),
            users =
              if cfg.iroh_ssh_enable then
                {
                  "iroh-ssh" = {
                    group = "iroh-ssh",
                    home = "/var/lib/iroh-ssh",
                    description = "iroh-ssh peer daemon user",
                  },
                }
              else
                {},
            tmpfiles =
              [
                "d /run/aspen3-tablet-mode 0755 root root -",
                "d /run/onix-hw 0755 root root -",
              ]
              @ (if cfg.usb_nvme_enable then ["d %{cfg.usb_nvme_mount_point} 0755 root root -"] else []),
            udev_rules = {
              "70-aspen3-amdxdna.rules" = m%"
                # Strix Halo Ryzen AI / XDNA NPU access.
                SUBSYSTEM=="accel", KERNEL=="accel[0-9]*", GROUP="render", MODE="0666"
                # FTDI USB serial adapters for non-root dialout access.
                SUBSYSTEM=="usb", ATTRS{idVendor}=="0403", MODE="0664", GROUP="dialout"
                # Stable IR capture alias tagged for systemd emitter ordering.
                SUBSYSTEM=="video4linux", ENV{ID_PATH}=="pci-0000:c4:00.4-usb-0:1:1.2", ATTR{index}=="0", TAG+="systemd"
                # Detachable keyboard cover touchpad integration hint for libinput.
                ACTION=="add|change", SUBSYSTEM=="input", ENV{ID_INPUT_TOUCHPAD}=="1", ATTRS{idVendor}=="%{cfg.cover_vendor_id}", ATTRS{idProduct}=="%{cfg.cover_product_id}", ENV{ID_INPUT_TOUCHPAD_INTEGRATION}="internal"
                # Internal ELAN9008 touchscreen suspend wake source.
                ACTION=="add|change", SUBSYSTEM=="i2c", KERNEL=="i2c-ELAN9008:00", TEST=="power/wakeup", ATTR{power/wakeup}="enabled"
                # Rescan downstream PCIe buses after USB4 DEG2 bridge authorization.
                ACTION=="add|change", SUBSYSTEM=="thunderbolt", ATTR{authorized}=="1", TAG+="systemd", ENV{SYSTEMD_WANTS}+="usb4-pci-rescan.service"
              "%,
              "85-aspen3-power-profile.rules" = m%"
                # Re-evaluate power-profiles-daemon on AC/USB-PD or USB4 dock transitions.
                SUBSYSTEM=="power_supply", ATTR{type}=="Mains|USB", RUN+="%{p.systemd}/bin/systemctl --no-block start aspen3-power-profile.service"
                SUBSYSTEM=="thunderbolt", ENV{DEVTYPE}=="thunderbolt_device", ACTION=="add|remove|change", RUN+="%{p.systemd}/bin/systemctl --no-block start aspen3-power-profile.service"
              "%,
              "85-aspen3-tablet-mode.rules" = m%"
                # Re-evaluate tablet vs laptop mode on detachable keyboard cover add/remove.
                ACTION=="add|remove", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ENV{PRODUCT}=="%{cover_product_env}", RUN+="%{p.systemd}/bin/systemctl --no-block start aspen3-tablet-mode.service"
              "%,
            },
            dropins = {
              "user@%{uid_str}.service"."10-aspen3-memlock.conf" = m%"
                [Service]
                LimitMEMLOCK=%{memlock_bytes}
              "%,
            },
            files =
              {
                "security/limits.d/90-aspen3-xdna.conf".text = m%"
                  # XDNA NPU locked heap limit (PAM unit is KiB: %{std.to_string cfg.amdxdna_memlock_mib} MiB).
                  %{cfg.user} - memlock %{memlock_kib}
                "%,
                "systemd/logind.conf.d/20-aspen3-lid.conf".text = m%"
                  [Login]
                  HandleLidSwitchDocked=ignore
                  HandleLidSwitchExternalPower=ignore
                "%,
                "udev/hwdb.d/90-aspen3-asus-keys.hwdb".text = m%"
                  evdev:name:*:dmi:bvn*:bvr*:bd*:svnASUS*:pn*:*
                   KEYBOARD_KEY_ff31007c=f20
                "%,
                "aspen3-hardware/power-profile.nu" = {
                  text = power_profile_script,
                  mode = "0755",
                },
                "aspen3-hardware/tablet-mode.nu" = {
                  text = tablet_mode_script,
                  mode = "0755",
                },
                "aspen3-hardware/tablet-mode-sync.nu" = {
                  text = tablet_mode_sync_script,
                  mode = "0755",
                },
                "aspen3-hardware/usb4-pci-rescan.nu" = {
                  text = usb4_rescan_script,
                  mode = "0755",
                },
                "aspen3-hardware/c0sd-sysfs-perms.nu" = {
                  text = c0sd_perms_script,
                  mode = "0755",
                },
              }
              & (if cfg.herdr_iroh_enable then { "herdr-iroh/server.toml".text = herdr_iroh_toml } else {}),
            units =
              {
                "power-profiles-daemon.service" = {
                  sections = {
                    Unit = {
                      Description = "Power Profiles daemon",
                      Conflicts = ["tuned.service", "tlp.service", "auto-cpufreq.service", "system76-power.service"],
                      After = "dbus.service",
                    },
                    Service = {
                      Type = "dbus",
                      BusName = "org.freedesktop.UPower.PowerProfiles",
                      ExecStart = "%{p."power-profiles-daemon"}/libexec/power-profiles-daemon",
                      Restart = "on-failure",
                      StateDirectory = "power-profiles-daemon",
                      CapabilityBoundingSet = "CAP_SYS_ADMIN",
                      DevicePolicy = "closed",
                      IPAddressDeny = "any",
                      KeyringMode = "private",
                      LockPersonality = "yes",
                      MemoryDenyWriteExecute = "yes",
                      NoNewPrivileges = "yes",
                      PrivateDevices = "yes",
                      PrivateTmp = "yes",
                      PrivateNetwork = "yes",
                      PrivateUsers = "yes",
                      ProtectClock = "yes",
                      ProtectControlGroups = "yes",
                      ProtectHome = "yes",
                      ProtectHostname = "yes",
                      ProtectKernelLogs = "yes",
                      ProtectKernelModules = "yes",
                      ProtectProc = "invisible",
                      ProtectSystem = "strict",
                      RemoveIPC = "yes",
                      RestrictAddressFamilies = ["AF_UNIX", "AF_LOCAL", "AF_NETLINK"],
                      RestrictNamespaces = "yes",
                      RestrictRealtime = "yes",
                      RestrictSUIDSGID = "yes",
                      SystemCallFilter = ["@system-service", "~@resources @privileged"],
                      SystemCallErrorNumber = "EPERM",
                      SystemCallArchitectures = "native",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
                "aspen3-power-profile.service" = {
                  sections = {
                    Unit = {
                      Description = "Match the power profile to AC and USB4 dock state",
                      After = "power-profiles-daemon.service",
                      Wants = "power-profiles-daemon.service",
                    },
                    Service = {
                      Type = "oneshot",
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/aspen3-hardware/power-profile.nu",
                      RuntimeDirectory = "aspen3-power-profile",
                      RuntimeDirectoryPreserve = "yes",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
                "aspen3-tablet-mode.service" = {
                  sections = {
                    Unit = {
                      Description = "Record whether the aspen3 keyboard cover is attached",
                      After = "systemd-tmpfiles-setup.service",
                    },
                    Service = {
                      Type = "oneshot",
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/aspen3-hardware/tablet-mode.nu",
                      RuntimeDirectory = "onix-hw",
                      RuntimeDirectoryMode = "0755",
                      RuntimeDirectoryPreserve = "yes",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
                "usb4-pci-rescan.service" = {
                  sections = {
                    Unit = {
                      Description = "Rescan PCIe after USB4 authorization",
                      After = "bolt.service",
                      Wants = "bolt.service",
                    },
                    Service = {
                      Type = "oneshot",
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/aspen3-hardware/usb4-pci-rescan.nu",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
                "c0sd-sysfs-perms.service" = {
                  sections = {
                    Unit = {
                      Description = "Allow c0sd group to soft-cycle SD host controller",
                    },
                    Service = {
                      Type = "oneshot",
                      ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/aspen3-hardware/c0sd-sysfs-perms.nu",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
              }
              & nvme_units
              & herdr_units
              & iroh_ssh_units,
            user_units = {
              "aspen3-tablet-mode.path" = {
                sections = {
                  Unit.Description = "Watch the aspen3 keyboard cover state",
                  Path.PathChanged = "/run/aspen3-tablet-mode/state",
                },
                wanted_by = ["default.target"],
              },
              "aspen3-tablet-mode.service" = {
                sections = {
                  Unit = {
                    Description = "Start or stop the on-screen keyboard for tablet mode",
                    After = "graphical-session.target",
                    PartOf = "graphical-session.target",
                  },
                  Service = {
                    Type = "oneshot",
                    ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/aspen3-hardware/tablet-mode-sync.nu",
                  },
                },
                wanted_by = ["graphical-session.target"],
              },
            },
          },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        b3sum = "/nix/store/00000000000000000000000000000000-b3sum",
        "bitwarden-desktop" = "/nix/store/00000000000000000000000000000000-bitwarden-desktop",
        brightnessctl = "/nix/store/00000000000000000000000000000000-brightnessctl",
        "cargo-nextest" = "/nix/store/00000000000000000000000000000000-cargo-nextest",
        "cargo-sweep" = "/nix/store/00000000000000000000000000000000-cargo-sweep",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        curl = "/nix/store/00000000000000000000000000000000-curl",
        diffutils = "/nix/store/00000000000000000000000000000000-diffutils",
        gh = "/nix/store/00000000000000000000000000000000-gh",
        herdr = "/nix/store/00000000000000000000000000000000-herdr",
        "herdr-iroh" = "/nix/store/00000000000000000000000000000000-herdr-iroh",
        "iroh-ssh" = "/nix/store/00000000000000000000000000000000-iroh-ssh",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        openssh = "/nix/store/00000000000000000000000000000000-openssh",
        patchelf = "/nix/store/00000000000000000000000000000000-patchelf",
        "power-profiles-daemon" = "/nix/store/00000000000000000000000000000000-power-profiles-daemon",
        socat = "/nix/store/00000000000000000000000000000000-socat",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "aspen3-hardware",
              role_name = 'host,
              instance_name = "aspen3-hardware",
              machine_name = "aspen3",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let minimal =
        run {
          usb_nvme_enable | force = false,
          herdr_iroh_enable | force = false,
          iroh_ssh_enable | force = false,
        }
      in
      let uuid_nvme =
        run {
          usb_nvme_device | force = "/dev/disk/by-uuid/a47086f0-54df-4a9e-afec-94d06ad7e41b",
          usb_nvme_automount | force = false,
        }
      in
      let plain_cfg = {
        user = "brittonr",
        user_uid = 1555,
        amdxdna_memlock_mib = 256,
        usb_nvme_enable = true,
        usb_nvme_mount_point = "/mnt/usb4-nvme",
        usb_nvme_device = "/dev/disk/by-partlabel/disk-main-framework-root",
        usb_nvme_fs_type = "ext4",
        usb_nvme_automount = true,
        cover_vendor_id = "0b05",
        cover_product_id = "1a30",
        herdr_iroh_enable = true,
        herdr_iroh_allowed_peers = [
          {
            name = "britton-grok",
            endpoint_id = "8f9a3e1c7b464c60cce5bccf653b043ff444c2fa524828a2f7a66d0495153311",
            methods = "full",
          },
        ],
        iroh_ssh_enable = true,
        iroh_ssh_port = 22,
      }
      in
      let has_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      let mount_unit = sample.units."mnt-usb4\\x2dnvme.mount" in
      let automount_unit = sample.units."mnt-usb4\\x2dnvme.automount" in
      let power_script = sample.files."aspen3-hardware/power-profile.nu".text in
      let tablet_script = sample.files."aspen3-hardware/tablet-mode.nu".text in
      [
        # Positive: JSON-serializable defaults and zero Nix packages
        std.is_string (std.serialize 'Json plain_cfg),
        !(std.array.any has_nix_pkg interface.packages),
        sample.kernel.modules == ["amdxdna", "kvm-amd"],
        std.array.elem "pci=realloc=on,hpmmioprefsize=1G" sample.kernel.params,

        # Positive: amdxdna NPU udev rule + 256 MiB memlock limit (PAM KiB + user@ dropin bytes)
        std.string.contains "SUBSYSTEM==\"accel\", KERNEL==\"accel[0-9]*\", GROUP=\"render\", MODE=\"0666\"" sample.udev_rules."70-aspen3-amdxdna.rules",
        std.string.contains "brittonr - memlock 262144" sample.files."security/limits.d/90-aspen3-xdna.conf".text,
        std.string.contains "LimitMEMLOCK=268435456" sample.dropins."user@1555.service"."10-aspen3-memlock.conf",

        # Positive: optional /mnt/usb4-nvme nofail mount + automount units
        mount_unit.sections.Mount.What == "/dev/disk/by-partlabel/disk-main-framework-root",
        mount_unit.sections.Mount.Where == "/mnt/usb4-nvme",
        mount_unit.sections.Mount.Type == "ext4",
        std.string.contains "nofail" mount_unit.sections.Mount.Options,
        std.string.contains "noauto" mount_unit.sections.Mount.Options,
        mount_unit.wanted_by == [],
        automount_unit.sections.Automount.Where == "/mnt/usb4-nvme",
        automount_unit.wanted_by == ["multi-user.target"],
        uuid_nvme.units."mnt-usb4\\x2dnvme.mount".sections.Mount.What == "/dev/disk/by-uuid/a47086f0-54df-4a9e-afec-94d06ad7e41b",
        !(std.record.has_field "mnt-usb4\\x2dnvme.automount" uuid_nvme.units),
        !(std.record.has_field "mnt-usb4\\x2dnvme.mount" minimal.units),

        # Positive: power-profile & tablet-mode udev rules, systemd units, and pure-Nushell helpers
        std.string.contains "start aspen3-power-profile.service" sample.udev_rules."85-aspen3-power-profile.rules",
        std.string.contains "ENV{PRODUCT}==\"b05/1a30/*\"" sample.udev_rules."85-aspen3-tablet-mode.rules",
        sample.dbus_packages == [mock_packages."power-profiles-daemon"],
        sample.units."power-profiles-daemon.service".sections.Service.BusName == "org.freedesktop.UPower.PowerProfiles",
        sample.units."power-profiles-daemon.service".wanted_by == ["multi-user.target"],
        sample.units."aspen3-power-profile.service".sections.Service.RuntimeDirectory == "aspen3-power-profile",
        std.string.contains "powerprofilesctl list" power_script,
        std.string.contains "onix.hw.form-factor.v1" power_script,
        std.string.contains "/run/onix-hw/form-factor.json" power_script,
        std.string.contains "onix.hw.form-factor.v1" tablet_script,
        std.string.contains "/run/onix-hw/form-factor.json" tablet_script,
        std.string.contains "recommended_scale" tablet_script,
        std.string.contains "recommended_density" tablet_script,
        std.string.contains "osk_enabled" tablet_script,
        std.string.contains "chmod 0644" tablet_script,
        std.string.contains "mv -Tf" tablet_script,
        std.array.elem "d /run/onix-hw 0755 root root -" sample.tmpfiles,
        sample.units."aspen3-tablet-mode.service".sections.Service.RuntimeDirectory == "onix-hw",
        sample.units."aspen3-tablet-mode.service".sections.Service.RuntimeDirectoryMode == "0755",
        sample.units."aspen3-tablet-mode.service".wanted_by == ["multi-user.target"],
        sample.user_units."aspen3-tablet-mode.path".sections.Path.PathChanged == "/run/aspen3-tablet-mode/state",
        sample.user_units."aspen3-tablet-mode.service".wanted_by == ["graphical-session.target"],
        std.string.contains "#!%{mock_packages.nushell}/bin/nu" power_script,
        std.string.contains "#!%{mock_packages.nushell}/bin/nu" tablet_script,
        !(std.string.contains "/bin/sh" power_script),
        !(std.string.contains "/bin/bash" tablet_script),

        # Positive: herdr-iroh and iroh-ssh service hooks
        sample.units."herdr-iroh.service".sections.Service.User == "brittonr",
        std.string.contains "herdr-iroh serve --config /etc/herdr-iroh/server.toml --state-dir /var/lib/herdr-iroh" sample.units."herdr-iroh.service".sections.Service.ExecStart,
        std.string.contains "8f9a3e1c7b464c60cce5bccf653b043ff444c2fa524828a2f7a66d0495153311" sample.files."herdr-iroh/server.toml".text,
        sample.units."iroh-ssh.service".sections.Service.ExecStart == "%{mock_packages."iroh-ssh"}/bin/iroh-ssh server --persist --ssh-port 22",
        !(std.record.has_field "herdr-iroh.service" minimal.units),
        !(std.record.has_field "iroh-ssh.service" minimal.units),

        # Negative: fail-closed contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { amdxdna_memlock_mib | force = 32 }))
          "amdxdna_memlock_mib",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { usb_nvme_mount_point | force = "mnt/usb4-nvme" }))
          "usb_nvme_mount_point",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { usb_nvme_device | force = "/dev/../etc/passwd" }))
          "usb_nvme_device",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { usb_nvme_fs_type | force = "ntfs" }))
          "usb_nvme_fs_type",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cover_vendor_id | force = "ZZZZ" }))
          "cover_vendor_id",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_ssh_port | force = 0 }))
          "iroh_ssh_port",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { herdr_iroh_allowed_peers | force = [{ name = "bad", endpoint_id = "short", methods = "full" }] }))
          "herdr_iroh_allowed_peers",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
