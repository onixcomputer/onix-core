# Declarative OnixOS service module for read-only kernel EROFS / composefs
# Mantle store mounting backed by Aspen CAS (`/var/lib/kiln-mantle/cas/objects`).
#
# Mounts a deterministic read-only EROFS image (`ro,loop,nodev,nosuid`) at
# `/mantle/erofs-store` (and optionally a read-only kernel `overlayfs` with
# `lowerdir=/mantle/erofs-store:/var/lib/kiln-mantle/cas/objects`) so the Linux
# kernel page cache serves hot store reads directly with zero FUSE bounces.
#
# Compile-time Nickel contracts enforce:
#   - Strictly read-only hardened mount options (`ro`, `nodev`, `nosuid`; rejects `rw`, `suid`, `dev`)
#   - Deterministic persistent `.erofs` image path (rejects `/tmp`, `/run`, `/nix/store`, `..`)
#   - Host-visible mount propagation (`MountFlags = "shared"` + zero mount-namespace-isolating directives)
#   - Graceful fallback when the EROFS image has not yet been built (`require_erofs = false`)
#
# Pure Nickel + pure Nushell activator (zero Python, zero POSIX/sh, zero Nix binaries).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let _mount_ns_isolating_directives : Array String = [
    "InaccessiblePaths",
    "ProtectHome",
    "ProtectSystem",
    "PrivateTmp",
    "PrivateMounts",
    "ReadWritePaths",
    "ReadOnlyPaths",
    "BindPaths",
  ]
  in
  let is_persistent_non_store_path = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/tmp" || std.string.is_match "^/tmp/" v)
    && !(v == "/var/tmp" || std.string.is_match "^/var/tmp/" v)
    && !(v == "/run" || std.string.is_match "^/run/" v)
  in
  let is_deterministic_erofs_image_path = fun v =>
    is_persistent_non_store_path v
    && std.string.is_match "\\.erofs$" v
  in
  let is_composefs_mountpoint = fun v =>
    disk_headroom.is_safe_absolute_path v
    && std.string.is_match "^/mantle/[A-Za-z0-9._-]+$" v
    && v != "/mantle/store"
    && !(credentials.is_forbidden_secret_path v)
  in
  let is_optional_overlay_mountpoint = fun v =>
    std.is_string v && (v == "" || is_composefs_mountpoint v)
  in
  let is_cas_objects_dir = fun v =>
    is_persistent_non_store_path v
    && std.string.is_match "/objects$" v
  in
  let is_manifest_receipt_path = fun v =>
    is_persistent_non_store_path v
    && std.string.is_match "\\.json$" v
  in
  let is_allowed_erofs_mount_opt = fun tok =>
    tok == "ro"
    || tok == "loop"
    || tok == "nodev"
    || tok == "nosuid"
    || tok == "noatime"
    || tok == "dax"
    || std.string.is_match "^cache_strategy=(disabled|readahead|readaround)$" tok
    || std.string.is_match "^(fsid|domain_id)=[A-Za-z0-9._-]+$" tok
  in
  let is_valid_readonly_mount_options = fun v =>
    if !(std.is_string v) || std.string.length v == 0 || std.string.contains ".." v then
      false
    else if !(std.string.is_match "^[A-Za-z0-9_,=.-]+$" v) then
      false
    else
      let opts = std.string.split "," v in
      std.array.all is_allowed_erofs_mount_opt opts
      && std.array.elem "ro" opts
      && std.array.elem "nodev" opts
      && std.array.elem "nosuid" opts
      && !(std.array.elem "rw" opts)
      && !(std.array.elem "suid" opts)
      && !(std.array.elem "dev" opts)
  in
  let is_host_visible_mount_flags = fun v =>
    std.is_string v && v == "shared"
  in
  let is_valid_compression = fun v =>
    std.is_string v && (v == "lz4hc" || v == "none")
  in
  let _validate_settings_impl = fun cfg =>
    if !(is_deterministic_erofs_image_path cfg.erofs_image_path) then
      'Error {
        message = "mantle-composefs-store: erofs_image_path '%{std.to_string cfg.erofs_image_path}' must be a deterministic persistent absolute path ending in '.erofs' outside /tmp, /var/tmp, /run, /nix/store, and /run/secrets without '..'",
      }
    else if !(is_composefs_mountpoint cfg.mountpoint) then
      'Error {
        message = "mantle-composefs-store: mountpoint '%{std.to_string cfg.mountpoint}' must be a clean mountpoint directly under '/mantle/' distinct from '/mantle/store'",
      }
    else if !(is_optional_overlay_mountpoint cfg.overlay_mountpoint) then
      'Error {
        message = "mantle-composefs-store: overlay_mountpoint '%{std.to_string cfg.overlay_mountpoint}' must be empty or a clean mountpoint directly under '/mantle/' distinct from '/mantle/store'",
      }
    else if cfg.overlay_mountpoint != "" && cfg.overlay_mountpoint == cfg.mountpoint then
      'Error {
        message = "mantle-composefs-store: overlay_mountpoint '%{cfg.overlay_mountpoint}' must differ from mountpoint '%{cfg.mountpoint}'",
      }
    else if !(is_cas_objects_dir cfg.cas_objects_dir) then
      'Error {
        message = "mantle-composefs-store: cas_objects_dir '%{std.to_string cfg.cas_objects_dir}' must be a persistent non-store path ending in '/objects'",
      }
    else if !(is_manifest_receipt_path cfg.manifest_receipt_path) then
      'Error {
        message = "mantle-composefs-store: manifest_receipt_path '%{std.to_string cfg.manifest_receipt_path}' must be a persistent non-store path ending in '.json'",
      }
    else if !(is_valid_readonly_mount_options cfg.mount_options) then
      'Error {
        message = "mantle-composefs-store: mount_options '%{std.to_string cfg.mount_options}' must enforce read-only hardened flags including 'ro', 'nodev', and 'nosuid' (and forbid 'rw', 'suid', 'dev')",
      }
    else if !(is_host_visible_mount_flags cfg.mount_flags) then
      'Error {
        message = "mantle-composefs-store: mount_flags '%{std.to_string cfg.mount_flags}' must equal 'shared' so kernel EROFS/overlayfs mounts are host-visible",
      }
    else if !(is_valid_compression cfg.compression) then
      'Error {
        message = "mantle-composefs-store: compression '%{std.to_string cfg.compression}' must be strictly 'lz4hc' or 'none'",
      }
    else if !(disk_headroom.is_positive_int cfg.timeout_start_sec) || cfg.timeout_start_sec > 600 then
      'Error {
        message = "mantle-composefs-store: timeout_start_sec must be a positive integer in 1..=600",
      }
    else
      'Ok
  in
  let DeterministicErofsImagePath =
    std.contract.custom (fun label value =>
      if is_deterministic_erofs_image_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid erofs_image_path '%{std.to_string value}': expected persistent absolute path ending in '.erofs' outside /tmp, /run, /nix/store, and /run/secrets"
        |> std.contract.blame
    )
  in
  let ComposefsMountpoint =
    std.contract.custom (fun label value =>
      if is_composefs_mountpoint value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid mountpoint '%{std.to_string value}': expected '/mantle/<name>' distinct from '/mantle/store'"
        |> std.contract.blame
    )
  in
  let OptionalOverlayMountpoint =
    std.contract.custom (fun label value =>
      if is_optional_overlay_mountpoint value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid overlay_mountpoint '%{std.to_string value}': expected empty string or '/mantle/<name>' distinct from '/mantle/store'"
        |> std.contract.blame
    )
  in
  let CasObjectsDir =
    std.contract.custom (fun label value =>
      if is_cas_objects_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid cas_objects_dir '%{std.to_string value}': expected persistent non-store path ending in '/objects'"
        |> std.contract.blame
    )
  in
  let ManifestReceiptPath =
    std.contract.custom (fun label value =>
      if is_manifest_receipt_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid manifest_receipt_path '%{std.to_string value}': expected persistent non-store path ending in '.json'"
        |> std.contract.blame
    )
  in
  let ReadOnlyMountOptions =
    std.contract.custom (fun label value =>
      if is_valid_readonly_mount_options value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid mount_options '%{std.to_string value}': must include 'ro', 'nodev', and 'nosuid' and forbid 'rw', 'suid', 'dev'"
        |> std.contract.blame
    )
  in
  let HostVisibleMountFlags =
    std.contract.custom (fun label value =>
      if is_host_visible_mount_flags value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid mount_flags '%{std.to_string value}': must strictly equal 'shared' for host-visible mounts"
        |> std.contract.blame
    )
  in
  let ErofsCompression =
    std.contract.custom (fun label value =>
      if is_valid_compression value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid compression '%{std.to_string value}': must be 'lz4hc' or 'none'"
        |> std.contract.blame
    )
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let _validated =
      _validate_settings_impl cfg
      |> match {
        'Ok => true,
        'Error e => std.fail_with e.message,
      }
    in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let mount_bin = "%{p."util-linux-bin"}/bin/mount" in
    let umount_bin = "%{p."util-linux-bin"}/bin/umount" in
    let mountpoint_bin = "%{p."util-linux-bin"}/bin/mountpoint" in
    let modprobe_bin = "%{p.kmod}/bin/modprobe" in
    let erofs_parent_dir = disk_headroom.parent_dir cfg.erofs_image_path in
    let receipt_parent_dir = disk_headroom.parent_dir cfg.manifest_receipt_path in
    let activator_rel = "mantle-composefs/activate-composefs-store.nu" in
    let activator_abs = "/etc/%{activator_rel}" in
    let config_rel = "mantle-composefs/config.json" in
    let timeout_str = std.to_string cfg.timeout_start_sec in
    let require_erofs_lit = if cfg.require_erofs then "true" else "false" in
    let verify_receipt_lit = if cfg.verify_manifest_receipt then "true" else "false" in
    let config_json =
      std.serialize 'Json {
        schema = "mantle.composefs-service-config.v1",
        erofs_image_path = cfg.erofs_image_path,
        manifest_receipt_path = cfg.manifest_receipt_path,
        mountpoint = cfg.mountpoint,
        overlay_mountpoint = cfg.overlay_mountpoint,
        cas_objects_dir = cfg.cas_objects_dir,
        mount_options = cfg.mount_options,
        mount_flags = cfg.mount_flags,
        compression = cfg.compression,
        require_erofs = cfg.require_erofs,
        verify_manifest_receipt = cfg.verify_manifest_receipt,
      }
      ++ "\n"
    in
    let activator_script = m%"
#!%{nu_bin}
# Pure-Nushell activator for read-only kernel EROFS / composefs Mantle store.
# Managed declaratively by OnixOS service `onix-core/mantle-composefs-store`.
# Zero Python, zero POSIX/sh. Runs with MountFlags=shared for host-visible mounts.

const EROFS_IMAGE_PATH = %{disk_headroom.nu_quote cfg.erofs_image_path}
const MANIFEST_RECEIPT_PATH = %{disk_headroom.nu_quote cfg.manifest_receipt_path}
const MOUNTPOINT = %{disk_headroom.nu_quote cfg.mountpoint}
const OVERLAY_MOUNTPOINT = %{disk_headroom.nu_quote cfg.overlay_mountpoint}
const CAS_OBJECTS_DIR = %{disk_headroom.nu_quote cfg.cas_objects_dir}
const MOUNT_OPTIONS = %{disk_headroom.nu_quote cfg.mount_options}
const REQUIRE_EROFS = %{require_erofs_lit}
const VERIFY_RECEIPT = %{verify_receipt_lit}
const MOUNT_BIN = %{disk_headroom.nu_quote mount_bin}
const UMOUNT_BIN = %{disk_headroom.nu_quote umount_bin}
const MOUNTPOINT_BIN = %{disk_headroom.nu_quote mountpoint_bin}
const MODPROBE_BIN = %{disk_headroom.nu_quote modprobe_bin}
const STATUS_FILE = "/run/mantle-composefs/status.v1.json"

def write-status [state: string, detail: string]: nothing -> nothing {
  let parent = ($STATUS_FILE | path dirname)
  try {
    mkdir $parent
    let tmp = ($parent | path join $".status.(random uuid).tmp")
    let doc = {
      schema: "mantle.composefs-status.v1"
      state: $state
      detail: $detail
      erofs_image_path: $EROFS_IMAGE_PATH
      mountpoint: $MOUNTPOINT
      overlay_mountpoint: $OVERLAY_MOUNTPOINT
      mount_options: $MOUNT_OPTIONS
    }
    (($doc | to json --indent 2) + "\n") | save -f $tmp
    mv -f $tmp $STATUS_FILE
  } catch { }
}

def fail-or-graceful [state: string, reason: string]: nothing -> nothing {
  write-status $state $reason
  if $REQUIRE_EROFS {
    print -e $"mantle-composefs-store: FATAL [require_erofs=true]: ($reason)"
    exit 1
  } else {
    print $"mantle-composefs-store: graceful fallback [require_erofs=false]: ($reason)"
    exit 0
  }
}

def kernel-supports-erofs []: nothing -> bool {
  if ($MODPROBE_BIN | path exists) {
    let _ = (try { ^$MODPROBE_BIN erofs | complete } catch { { exit_code: 1 } })
    let _ = (try { ^$MODPROBE_BIN overlay | complete } catch { { exit_code: 1 } })
  }
  if ("/proc/filesystems" | path exists) {
    let fs_list = (try { open --raw /proc/filesystems } catch { "" })
    if ($fs_list | str contains "erofs") {
      return true
    }
  }
  let modprobe_bin = (which modprobe | get -o 0.path | default "")
  if ($modprobe_bin | is-not-empty) {
    let mp = (try { ^$modprobe_bin erofs | complete } catch { { exit_code: 1 } })
    let _ = (try { ^$modprobe_bin overlay | complete } catch { { exit_code: 1 } })
    if $mp.exit_code == 0 {
      return true
    }
  }
  false
}

def verify-manifest-receipt-if-present []: nothing -> nothing {
  if not $VERIFY_RECEIPT {
    return
  }
  if not ($MANIFEST_RECEIPT_PATH | path exists) {
    return
  }
  let doc = (try { open --raw $MANIFEST_RECEIPT_PATH | from json } catch { null })
  if $doc == null {
    fail-or-graceful "invalid_receipt" $"manifest receipt at ($MANIFEST_RECEIPT_PATH) is not valid JSON"
  }
  let schema = ($doc | get -o schema | default "")
  if $schema != "mantle.composefs-image.v1" {
    fail-or-graceful "invalid_receipt" $"unexpected receipt schema '($schema)', expected 'mantle.composefs-image.v1'"
  }
  let fsverity_ok = ($doc | get -o fsverity_enabled | default false)
  if not $fsverity_ok {
    fail-or-graceful "invalid_receipt" $"manifest receipt at ($MANIFEST_RECEIPT_PATH) has fsverity_enabled=false"
  }
}

def verify-mounted-readonly [target: string, fstype: string]: nothing -> bool {
  if not ("/proc/mounts" | path exists) {
    return false
  }
  let rows = (
    open --raw /proc/mounts
    | lines
    | where { |line|
        let cols = ($line | split row " ")
        (($cols | length) >= 4) and (($cols | get 1) == $target) and (($cols | get 2) == $fstype)
      }
  )
  if ($rows | is-empty) {
    return false
  }
  let opts = (($rows | last | split row " " | get 3) | split row ",")
  ("ro" in $opts) and ("nodev" in $opts) and ("nosuid" in $opts)
}

def unmount-all []: nothing -> nothing {
  if ($OVERLAY_MOUNTPOINT | is-not-empty) {
    let chk_ov = (try { ^$MOUNTPOINT_BIN -q $OVERLAY_MOUNTPOINT | complete } catch { { exit_code: 1 } })
    if $chk_ov.exit_code == 0 {
      let _ = (try { ^$UMOUNT_BIN $OVERLAY_MOUNTPOINT | complete } catch { { exit_code: 1 } })
    }
  }
  let chk = (try { ^$MOUNTPOINT_BIN -q $MOUNTPOINT | complete } catch { { exit_code: 1 } })
  if $chk.exit_code == 0 {
    let _ = (try { ^$UMOUNT_BIN $MOUNTPOINT | complete } catch { { exit_code: 1 } })
  }
  write-status "unmounted" "cleanly unmounted composefs/EROFS mounts"
}

def main [
  --reload  # Remount EROFS and optional overlayfs cleanly
  --unmount # Unmount overlayfs and EROFS mountpoints cleanly
]: nothing -> nothing {
  if $unmount {
    unmount-all
    return
  }

  if not ($EROFS_IMAGE_PATH | path exists) {
    fail-or-graceful "deferred_image_not_built" $"EROFS image not yet built at ($EROFS_IMAGE_PATH); run build-composefs-erofs.nu to generate it"
  }

  if not (kernel-supports-erofs) {
    fail-or-graceful "kernel_erofs_unavailable" "kernel lacks EROFS filesystem support (/proc/filesystems missing erofs)"
  }

  verify-manifest-receipt-if-present

  mkdir $MOUNTPOINT
  let chk_erofs = (try { ^$MOUNTPOINT_BIN -q $MOUNTPOINT | complete } catch { { exit_code: 1 } })
  if $reload and ($chk_erofs.exit_code == 0) {
    unmount-all
  }

  let already_erofs = (try { ^$MOUNTPOINT_BIN -q $MOUNTPOINT | complete } catch { { exit_code: 1 } })
  if $already_erofs.exit_code != 0 {
    let mnt = (try { ^$MOUNT_BIN -t erofs -o $MOUNT_OPTIONS $EROFS_IMAGE_PATH $MOUNTPOINT | complete } catch { { exit_code: 1, stderr: "mount failed" } })
    if $mnt.exit_code != 0 {
      fail-or-graceful "mount_failed" $"failed to mount EROFS ($EROFS_IMAGE_PATH) at ($MOUNTPOINT): ($mnt.stderr | str trim)"
    }
  }

  if not (verify-mounted-readonly $MOUNTPOINT "erofs") {
    fail-or-graceful "mount_verification_failed" $"($MOUNTPOINT) did not verify as read-only erofs (ro,nodev,nosuid)"
  }

  if ($OVERLAY_MOUNTPOINT | is-not-empty) and ($CAS_OBJECTS_DIR | path exists) {
    mkdir $OVERLAY_MOUNTPOINT
    let chk_ov = (try { ^$MOUNTPOINT_BIN -q $OVERLAY_MOUNTPOINT | complete } catch { { exit_code: 1 } })
    if $chk_ov.exit_code != 0 {
      let ov_opts = $"ro,nodev,nosuid,lowerdir=($MOUNTPOINT):($CAS_OBJECTS_DIR)"
      let ov_res = (try { ^$MOUNT_BIN -t overlay overlay -o $ov_opts $OVERLAY_MOUNTPOINT | complete } catch { { exit_code: 1, stderr: "overlay mount failed" } })
      if $ov_res.exit_code != 0 {
        fail-or-graceful "overlay_mount_failed" $"failed to mount overlayfs at ($OVERLAY_MOUNTPOINT): ($ov_res.stderr | str trim)"
      }
    }
    if not (verify-mounted-readonly $OVERLAY_MOUNTPOINT "overlay") {
      fail-or-graceful "overlay_verification_failed" $"($OVERLAY_MOUNTPOINT) did not verify as read-only overlayfs (ro,nodev,nosuid)"
    }
  }

  write-status "active" $"mounted read-only EROFS at ($MOUNTPOINT) with options ($MOUNT_OPTIONS)"
  print $"mantle-composefs-store: active read-only EROFS at ($MOUNTPOINT)"
}
"% in
    let base_tmpfiles = [
      "d %{erofs_parent_dir} 0755 root root -",
      "d %{cfg.mountpoint} 0755 root root -",
    ]
    in
    let receipt_tmpfiles =
      if receipt_parent_dir == erofs_parent_dir then
        []
      else
        ["d %{receipt_parent_dir} 0755 root root -"]
    in
    let overlay_tmpfiles =
      if cfg.overlay_mountpoint == "" then
        []
      else
        ["d %{cfg.overlay_mountpoint} 0755 root root -"]
    in
    {
      output.host = {
        packages = [p.nushell, p."util-linux-bin", p.kmod],
        kernel = {
          modules = ["erofs", "overlay"],
        },
        tmpfiles = base_tmpfiles @ receipt_tmpfiles @ overlay_tmpfiles,
        files."%{config_rel}" = {
          text = config_json,
          mode = "0644",
        },
        files."%{activator_rel}" = {
          text = activator_script,
          mode = "0755",
        },
        units."mantle-composefs-store.service" = {
          sections = {
            Unit = {
              Description = "OnixOS read-only kernel EROFS / composefs Mantle store mount (%{cfg.mountpoint})",
              After = ["local-fs.target", "systemd-modules-load.service", "systemd-tmpfiles-setup.service"],
              Before = ["multi-user.target"],
            },
            Service = {
              Type = "oneshot",
              RemainAfterExit = "yes",
              ExecStart = "%{nu_bin} --no-config-file %{activator_abs}",
              ExecReload = "%{nu_bin} --no-config-file %{activator_abs} --reload",
              ExecStop = "%{nu_bin} --no-config-file %{activator_abs} --unmount",
              TimeoutStartSec = "%{timeout_str}s",
              MountFlags = cfg.mount_flags,
            },
          },
          wanted_by = ["multi-user.target"],
        },
      },
    }
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/mantle-composefs-store",
        description = "Declarative OnixOS read-only kernel EROFS / composefs Mantle store mount over Aspen CAS with compile-time read-only mount contracts, host-visible MountFlags=shared, and graceful fallback when the image is not yet built.",
        categories = ["onixos", "mantle", "storage", "cas"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Mounts Linux kernel EROFS and optional read-only overlayfs into the host mount namespace (MountFlags=shared) with zero FUSE bounces.",
          },
        ],
      },
      packages = ["nushell", "util-linux-bin=util-linux.bin", "kmod"],
      roles.host =
        {
          erofs_image_path
            | doc "Deterministic persistent path to the built EROFS image ending in '.erofs'."
            | DeterministicErofsImagePath
            | default
            = "/var/lib/kiln-mantle/erofs/mantle-store.erofs",
          manifest_receipt_path
            | doc "Path to the mantle.composefs-image.v1 JSON manifest receipt."
            | ManifestReceiptPath
            | default
            = "/var/lib/kiln-mantle/erofs/composefs-manifest.json",
          mountpoint
            | doc "Read-only kernel EROFS mountpoint under /mantle/ (distinct from /mantle/store)."
            | ComposefsMountpoint
            | default
            = "/mantle/erofs-store",
          overlay_mountpoint
            | doc "Optional read-only overlayfs mountpoint combining EROFS and Aspen CAS objects (empty disables overlay)."
            | OptionalOverlayMountpoint
            | default
            = "",
          cas_objects_dir
            | doc "Aspen CAS objects directory used as secondary read-only lowerdir for zero-copy composefs overlay."
            | CasObjectsDir
            | default
            = "/var/lib/kiln-mantle/cas/objects",
          mount_options
            | doc "Hardened read-only EROFS mount options (must include ro, nodev, nosuid; forbids rw, suid, dev)."
            | ReadOnlyMountOptions
            | default
            = "ro,loop,nodev,nosuid",
          mount_flags
            | doc "Systemd MountFlags propagation mode (locked to 'shared' so kernel mounts are host-visible)."
            | HostVisibleMountFlags
            | default
            = "shared",
          compression
            | doc "Deterministic EROFS compression algorithm ('lz4hc' or 'none')."
            | ErofsCompression
            | default
            = "lz4hc",
          require_erofs
            | doc "When false (default), gracefully falls back and exits 0 if the EROFS image is not yet built."
            | Bool
            | default
            = false,
          verify_manifest_receipt
            | doc "Verify mantle.composefs-image.v1 JSON receipt schema and fsverity_enabled=true when present."
            | Bool
            | default
            = true,
          timeout_start_sec
            | doc "Bounded systemd TimeoutStartSec in seconds (1..=600)."
            | onix.PositiveInteger
            | default
            = 60,
        } | SettingsConsistent,
    },

    impl = host_impl,

    tests =
      let mock_pkgs = {
        nushell = "/nix/store/00000000000000000000000000000000-nushell-0.116.1",
        "util-linux-bin" = "/nix/store/00000000000000000000000000000000-util-linux-2.42.4-bin",
        kmod = "/nix/store/00000000000000000000000000000000-kmod-31",
      }
      in
      let base_settings = {
        erofs_image_path | default = "/var/lib/kiln-mantle/erofs/mantle-store.erofs",
        manifest_receipt_path | default = "/var/lib/kiln-mantle/erofs/composefs-manifest.json",
        mountpoint | default = "/mantle/erofs-store",
        overlay_mountpoint | default = "",
        cas_objects_dir | default = "/var/lib/kiln-mantle/cas/objects",
        mount_options | default = "ro,loop,nodev,nosuid",
        mount_flags | default = "shared",
        compression | default = "lz4hc",
        require_erofs | default = false,
        verify_manifest_receipt | default = true,
        timeout_start_sec | default = 60,
      }
      in
      let out_graceful =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-composefs-store",
              role_name = 'host,
              instance_name = "mantle-composefs-store",
              machine_name = "aspen2",
              settings = base_settings,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out_overlay =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-composefs-store",
              role_name = 'host,
              instance_name = "mantle-composefs-store",
              machine_name = "aspen2",
              settings = base_settings & {
                overlay_mountpoint = "/mantle/composefs-store",
                require_erofs = true,
                compression = "none",
              },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let graceful_host = out_graceful.host | onix.host.HostOutput in
      let unit = graceful_host.units."mantle-composefs-store.service".sections.Unit in
      let svc = graceful_host.units."mantle-composefs-store.service".sections.Service in
      let act = graceful_host.files."mantle-composefs/activate-composefs-store.nu" in
      let act_ov = out_overlay.host.files."mantle-composefs/activate-composefs-store.nu" in
      let cfg_doc = std.deserialize 'Json graceful_host.files."mantle-composefs/config.json".text in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      let has_no_mount_ns_isolation = fun service_section =>
        std.array.all (fun dir => !(std.record.has_field dir service_section)) _mount_ns_isolating_directives
      in
      [
        # Positive unit, kernel module loading, config, and activator assertions
        !(std.array.any has_nix_pkg interface.packages),
        graceful_host.kernel.modules == ["erofs", "overlay"],
        std.array.elem "systemd-modules-load.service" unit.After,
        svc.Type == "oneshot",
        svc.RemainAfterExit == "yes",
        svc.MountFlags == "shared",
        has_no_mount_ns_isolation svc,
        has_no_mount_ns_isolation out_overlay.host.units."mantle-composefs-store.service".sections.Service,
        std.string.contains "/etc/mantle-composefs/activate-composefs-store.nu" svc.ExecStart,
        std.string.contains "--reload" svc.ExecReload,
        std.string.contains "--unmount" svc.ExecStop,
        out_graceful.host.units."mantle-composefs-store.service".wanted_by == ["multi-user.target"],

        # Declarative JSON config assertions
        out_graceful.host.files."mantle-composefs/config.json".mode == "0644",
        cfg_doc.schema == "mantle.composefs-service-config.v1",
        cfg_doc.erofs_image_path == "/var/lib/kiln-mantle/erofs/mantle-store.erofs",
        cfg_doc.mountpoint == "/mantle/erofs-store",
        cfg_doc.mount_options == "ro,loop,nodev,nosuid",
        cfg_doc.mount_flags == "shared",
        cfg_doc.require_erofs == false,

        # Pure-Nushell activator assertions (graceful fallback + strict overlay mode)
        act.mode == "0755",
        std.string.contains "/bin/nu" act.text,
        !(std.string.contains "/bin/sh" act.text),
        !(std.string.contains "python" act.text),
        std.string.contains "const REQUIRE_EROFS = false" act.text,
        std.string.contains "const MOUNT_OPTIONS = \"ro,loop,nodev,nosuid\"" act.text,
        std.string.contains "deferred_image_not_built" act.text,
        std.string.contains "lowerdir=" act.text,
        std.string.contains "const REQUIRE_EROFS = true" act_ov.text,
        std.string.contains "const OVERLAY_MOUNTPOINT = \"/mantle/composefs-store\"" act_ov.text,

        # Tmpfiles assertions
        std.array.elem "d /var/lib/kiln-mantle/erofs 0755 root root -" out_graceful.host.tmpfiles,
        std.array.elem "d /mantle/erofs-store 0755 root root -" out_graceful.host.tmpfiles,
        std.array.elem "d /mantle/composefs-store 0755 root root -" out_overlay.host.tmpfiles,

        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { mount_options = "rw,loop,nodev,nosuid" }))
          "read-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { mount_options = "ro,loop,nosuid" }))
          "nodev",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { mount_options = "ro,loop,nodev" }))
          "nosuid",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { erofs_image_path = "/var/lib/kiln-mantle/erofs/store.img" }))
          ".erofs",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { erofs_image_path = "/tmp/mantle-store.erofs" }))
          "erofs_image_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { erofs_image_path = "/var/lib/kiln-mantle/../store.erofs" }))
          "erofs_image_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { mount_flags = "private" }))
          "shared",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { mountpoint = "/mantle/store" }))
          "mountpoint",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { overlay_mountpoint = "/mantle/erofs-store" }))
          "must differ",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { compression = "zstd" }))
          "compression",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
