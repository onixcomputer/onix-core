# Declarative OnixOS service module for the Linux 7.3+ sleepable BPF LSM
# execve provenance gate (`lsm.s/bprm_check_security` -> `mantle_provenance_check`).
#
# Mounts `bpffs`, verifies BPF LSM + BTF + `bpf_dynptr_from_file` kernel support,
# loads `mantle_provenance_lsm.bpf.o`, attaches the `bprm_check_security` LSM link,
# pins the link + stats/policy maps under `/sys/fs/bpf/`, and configures runtime
# enforcement mode (`audit` or `enforce`) for `/mantle/store/` ELF64 binaries.
#
# Pure Nickel + pure Nushell activator (zero Python, zero POSIX/sh).
fun onix =>
  let is_clean_abs_path = fun s =>
    std.is_string s
    && std.string.length s > 1
    && std.string.is_match "^/[A-Za-z0-9._/-]+$" s
    && !(std.string.contains ".." s)
    && !(std.string.contains "//" s)
  in
  let is_bpf_object_path = fun s =>
    is_clean_abs_path s && std.string.is_match "\\.bpf\\.o$" s
  in
  let is_bpf_pin_path = fun s =>
    is_clean_abs_path s && std.string.is_match "^/sys/fs/bpf/[A-Za-z0-9._-]+$" s
  in
  let is_optional_abs_path = fun s =>
    std.is_string s && (s == "" || is_clean_abs_path s)
  in
  let is_provenance_mode = fun s =>
    std.is_string s && (s == "audit" || s == "enforce")
  in
  let is_hw_mask = fun s =>
    std.is_string s
    && std.string.length s > 0
    && (
      s == "any"
      || s == "hw"
      || s == "hardware"
      || s == "tpm2"
      || s == "apple_m1n1"
      || s == "sw_ephemeral"
      || std.string.is_match "^(tpm2|apple_m1n1|sw_ephemeral)(,(tpm2|apple_m1n1|sw_ephemeral))*$" s
    )
  in
  let _validate_settings_impl = fun value =>
    if !(is_bpf_object_path value.bpf_object_path) then
      'Error {
        message = "mantle-provenance-lsm: bpf_object_path '%{value.bpf_object_path}' must be a clean absolute path ending in '.bpf.o'",
      }
    else if !(is_bpf_pin_path value.bpf_link_pin_path) then
      'Error {
        message = "mantle-provenance-lsm: bpf_link_pin_path '%{value.bpf_link_pin_path}' must be a clean path directly under '/sys/fs/bpf/'",
      }
    else if !(is_bpf_pin_path value.bpf_mmap_link_pin_path) then
      'Error {
        message = "mantle-provenance-lsm: bpf_mmap_link_pin_path '%{value.bpf_mmap_link_pin_path}' must be a clean path directly under '/sys/fs/bpf/'",
      }
    else if !(is_bpf_pin_path value.stats_map_pin_path) then
      'Error {
        message = "mantle-provenance-lsm: stats_map_pin_path '%{value.stats_map_pin_path}' must be a clean path directly under '/sys/fs/bpf/'",
      }
    else if !(is_bpf_pin_path value.policy_map_pin_path) then
      'Error {
        message = "mantle-provenance-lsm: policy_map_pin_path '%{value.policy_map_pin_path}' must be a clean path directly under '/sys/fs/bpf/'",
      }
    else if !(is_bpf_pin_path value.digests_map_pin_path) then
      'Error {
        message = "mantle-provenance-lsm: digests_map_pin_path '%{value.digests_map_pin_path}' must be a clean path directly under '/sys/fs/bpf/'",
      }
    else if value.bpf_link_pin_path == value.stats_map_pin_path
      || value.bpf_link_pin_path == value.policy_map_pin_path
      || value.bpf_link_pin_path == value.bpf_mmap_link_pin_path
      || value.bpf_link_pin_path == value.digests_map_pin_path
      || value.bpf_mmap_link_pin_path == value.stats_map_pin_path
      || value.bpf_mmap_link_pin_path == value.policy_map_pin_path
      || value.bpf_mmap_link_pin_path == value.digests_map_pin_path
      || value.stats_map_pin_path == value.policy_map_pin_path
      || value.stats_map_pin_path == value.digests_map_pin_path
      || value.policy_map_pin_path == value.digests_map_pin_path then
      'Error {
        message = "mantle-provenance-lsm: all bpffs pin paths (bpf_link, bpf_mmap_link, stats_map, policy_map, digests_map) must be mutually distinct",
      }
    else if !(is_optional_abs_path value.loader_bin) then
      'Error {
        message = "mantle-provenance-lsm: loader_bin '%{value.loader_bin}' must be empty or a clean absolute path",
      }
    else if !(is_optional_abs_path value.digests_file_path) then
      'Error {
        message = "mantle-provenance-lsm: digests_file_path '%{value.digests_file_path}' must be empty or a clean absolute path",
      }
    else if !(is_provenance_mode value.mode) then
      'Error {
        message = "mantle-provenance-lsm: mode '%{value.mode}' must be 'audit' or 'enforce'",
      }
    else if !(is_provenance_mode value.mmap_mode) then
      'Error {
        message = "mantle-provenance-lsm: mmap_mode '%{value.mmap_mode}' must be 'audit' or 'enforce'",
      }
    else if !(is_hw_mask value.hw_mask) then
      'Error {
        message = "mantle-provenance-lsm: hw_mask '%{value.hw_mask}' must be any|hw|tpm2|apple_m1n1|sw_ephemeral or comma-separated list",
      }
    else
      'Ok
  in
  let BpfObjectPath = std.contract.from_predicate is_bpf_object_path in
  let BpfPinPath = std.contract.from_predicate is_bpf_pin_path in
  let OptionalAbsPath = std.contract.from_predicate is_optional_abs_path in
  let ProvenanceMode = std.contract.from_predicate is_provenance_mode in
  let HwMask = std.contract.from_predicate is_hw_mask in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let mount_bin = "%{p."util-linux-bin"}/bin/mount" in
    let mountpoint_bin = "%{p."util-linux-bin"}/bin/mountpoint" in
    let activator_rel = "mantle-provenance/activate-mantle-provenance-lsm.nu" in
    let activator_abs = "/etc/%{activator_rel}" in
    let require_lsm_lit = if cfg.require_lsm then "true" else "false" in
    let require_allowlist_lit = if cfg.require_allowlist then "1" else "0" in
    let activator_script = m%"
#!%{nu_bin}
# Pure-Nushell activator for the Linux 7.3+ sleepable BPF LSM global execve +
# mmap(PROT_EXEC) provenance gate (Leap 2).
# Managed declaratively by OnixOS service `mantle-provenance-lsm`.

const BPF_OBJECT_PATH = "%{cfg.bpf_object_path}"
const BPF_LINK_PIN_PATH = "%{cfg.bpf_link_pin_path}"
const BPF_MMAP_LINK_PIN_PATH = "%{cfg.bpf_mmap_link_pin_path}"
const STATS_MAP_PIN_PATH = "%{cfg.stats_map_pin_path}"
const POLICY_MAP_PIN_PATH = "%{cfg.policy_map_pin_path}"
const DIGESTS_MAP_PIN_PATH = "%{cfg.digests_map_pin_path}"
const DIGESTS_FILE_PATH = "%{cfg.digests_file_path}"
const LOADER_BIN = "%{cfg.loader_bin}"
const MODE = "%{cfg.mode}"
const MMAP_MODE = "%{cfg.mmap_mode}"
const HW_MASK = "%{cfg.hw_mask}"
const REQUIRE_ALLOWLIST = "%{require_allowlist_lit}"
const REQUIRE_LSM = %{require_lsm_lit}
const MOUNT_BIN = "%{mount_bin}"
const MOUNTPOINT_BIN = "%{mountpoint_bin}"

def hw-kind-allowed [hw_kind: string, hw_mask: string]: nothing -> bool {
  if ($hw_mask == "any") or ($hw_mask == "0") {
    return ($hw_kind in ["tpm2", "apple_m1n1", "sw_ephemeral"])
  }
  if ($hw_mask == "hw") or ($hw_mask == "hardware") {
    return ($hw_kind in ["tpm2", "apple_m1n1"])
  }
  $hw_kind in ($hw_mask | split row ",")
}

def refresh-allowlist-file [hw_mask: string, out_file: string]: nothing -> int {
  if ($out_file | is-empty) {
    fail-or-noop "digests_file_path is empty"
  }
  let magic_bytes = 0x[4d 41 4e 54 4c 45 50 52 4f 56 30 31] # "MANTLEPROV01"
  let files = (
    try { glob "/mantle/store/**/*" } catch { [] }
    | where { |p| (not ($p | str contains "/.")) }
  )
  mut digests: list<string> = []
  for f in $files {
    let ptype = (try { $f | path type } catch { "" })
    if $ptype != "file" { continue }
    let meta = (try { ls -l $f | get -o 0 } catch { null })
    let sz = if $meta != null { ($meta.size | into int) } else { 0 }
    if $sz < 192 { continue }
    let trailer = (try { open --raw $f | bytes at ($sz - 128)..<$sz } catch { 0x[] })
    if ($trailer | bytes length) != 128 { continue }
    if ($trailer | bytes at 0..<12) != $magic_bytes { continue }
    let hw_raw = (try { $trailer | bytes at 112..<128 | decode utf-8 | split row (char nul) | first } catch { "" })
    if not (hw-kind-allowed $hw_raw $hw_mask) { continue }
    let b3_hex = ($trailer | bytes at 16..<48 | encode hex | str lowercase)
    if ($b3_hex =~ '^[0-9a-f]{64}$') and ($b3_hex != "0000000000000000000000000000000000000000000000000000000000000000") {
      $digests = ($digests | append $b3_hex)
    }
  }
  let uniq_digests = ($digests | uniq | sort)
  let parent = ($out_file | path dirname)
  mkdir $parent
  let tmp = $"($out_file).tmp.($nu.pid)"
  (($uniq_digests | str join "\n") + "\n") | save --force $tmp
  mv -f $tmp $out_file
  ($uniq_digests | length)
}

def fail-or-noop [reason: string]: nothing -> nothing {
  if $REQUIRE_LSM {
    print -e $"mantle-provenance-lsm: FATAL [require_lsm=true]: ($reason)"
    exit 1
  } else {
    print $"mantle-provenance-lsm: skipping gracefully [require_lsm=false]: ($reason)"
    exit 0
  }
}

def kernel-supports-provenance-lsm []: nothing -> bool {
  if not ("/sys/kernel/btf/vmlinux" | path exists) {
    return false
  }
  if not ("/sys/kernel/security/lsm" | path exists) {
    return false
  }
  let lsms = (try { open --raw /sys/kernel/security/lsm | str trim | split row "," } catch { [] })
  if not ("bpf" in $lsms) {
    return false
  }
  if ("/proc/kallsyms" | path exists) {
    let syms = (try { open --raw /proc/kallsyms } catch { "" })
    if ($syms | str contains "bpf_dynptr_from_file") {
      return true
    }
  }
  false
}

def ensure-bpffs []: nothing -> nothing {
  let chk = (try { ^$MOUNTPOINT_BIN -q /sys/fs/bpf | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
  if $chk.exit_code == 0 {
    return
  }
  let mnt = (try { ^$MOUNT_BIN -t bpf bpffs /sys/fs/bpf | complete } catch { { exit_code: 1, stdout: "", stderr: "mount invocation failed" } })
  if $mnt.exit_code != 0 {
    fail-or-noop $"failed to mount bpffs at /sys/fs/bpf: ($mnt.stderr | str trim)"
  }
}

def activate-lsm [reload: bool, mode: string, mmap_mode: string, hw_mask: string]: nothing -> nothing {
  if ($LOADER_BIN | is-empty) or (not ($LOADER_BIN | path exists)) {
    fail-or-noop $"loader binary not staged at ($LOADER_BIN)"
  }

  mut allowlist_args: list<string> = []
  if $REQUIRE_ALLOWLIST == "1" {
    if ($DIGESTS_FILE_PATH | is-empty) {
      fail-or-noop "require_allowlist=true requires a non-empty digests_file_path"
    }
    let has_digests = if ($DIGESTS_FILE_PATH | path exists) {
      let non_empty = (try { open --raw $DIGESTS_FILE_PATH | lines | where { |l| let t = ($l | str trim); ($t | is-not-empty) and (not ($t | str starts-with "#")) } | length } catch { 0 })
      $non_empty > 0
    } else {
      false
    }
    if not $has_digests {
      let seeded = (refresh-allowlist-file $hw_mask $DIGESTS_FILE_PATH)
      if $seeded <= 0 {
        fail-or-noop $"require_allowlist=true but zero stamped ELF64 digests found under /mantle/store for hw_mask=($hw_mask)"
      }
    }
    $allowlist_args = ["--allow-digests-file" $DIGESTS_FILE_PATH]
  } else if ($DIGESTS_FILE_PATH | is-not-empty) and ($DIGESTS_FILE_PATH | path exists) {
    $allowlist_args = ["--allow-digests-file" $DIGESTS_FILE_PATH]
  }

  let already_pinned = (
    ($BPF_LINK_PIN_PATH | path exists)
    and ($BPF_MMAP_LINK_PIN_PATH | path exists)
    and ($STATS_MAP_PIN_PATH | path exists)
    and ($POLICY_MAP_PIN_PATH | path exists)
    and ($DIGESTS_MAP_PIN_PATH | path exists)
  )

  if (not $reload) and $already_pinned {
    let upd = (
      try {
        ^$LOADER_BIN --mode $mode --mmap-mode $mmap_mode --hw-mask $hw_mask --require-allowlist $REQUIRE_ALLOWLIST --pin-policy $POLICY_MAP_PIN_PATH --pin-digests $DIGESTS_MAP_PIN_PATH ...$allowlist_args | complete
      } catch {
        { exit_code: 1, stdout: "", stderr: "loader policy update failed" }
      }
    )
    if $upd.exit_code != 0 {
      fail-or-noop $"failed to update pinned policy mode=($mode) mmap_mode=($mmap_mode) hw_mask=($hw_mask): ($upd.stderr | str trim)"
    }
    print ($upd.stdout | str trim)
    return
  }

  if not ($BPF_OBJECT_PATH | path exists) {
    fail-or-noop $"BPF LSM object not staged at ($BPF_OBJECT_PATH)"
  }

  let res = (
    try {
      ^$LOADER_BIN --load --obj $BPF_OBJECT_PATH --pin-link $BPF_LINK_PIN_PATH --pin-mmap-link $BPF_MMAP_LINK_PIN_PATH --pin-stats $STATS_MAP_PIN_PATH --pin-policy $POLICY_MAP_PIN_PATH --pin-digests $DIGESTS_MAP_PIN_PATH --mode $mode --mmap-mode $mmap_mode --hw-mask $hw_mask --require-allowlist $REQUIRE_ALLOWLIST ...$allowlist_args | complete
    } catch {
      { exit_code: 1, stdout: "", stderr: "loader execution failed" }
    }
  )
  if $res.exit_code != 0 {
    fail-or-noop $"($LOADER_BIN) failed to load ($BPF_OBJECT_PATH): ($res.stderr | str trim)"
  }
  print ($res.stdout | str trim)
}

def main [
  --reload                   # Force re-loading BPF LSM object and re-pinning links/maps
  --refresh-allowlist        # Regenerate trusted-digests.txt from /mantle/store and seed BPF map
  --stats                    # Print live JSON telemetry counters from pinned maps
  --mode: string = ""        # Optional override for bprm policy mode ('audit' or 'enforce')
  --mmap-mode: string = ""   # Optional override for mmap(PROT_EXEC) mode ('audit' or 'enforce')
  --hw-mask: string = ""     # Optional override for hardware attestation bitmask
]: nothing -> nothing {
  if $stats {
    if ($LOADER_BIN | is-empty) or (not ($LOADER_BIN | path exists)) {
      print -e $"mantle-provenance-lsm: loader binary missing at ($LOADER_BIN)"
      exit 1
    }
    let st = (^$LOADER_BIN --stats --pin-stats $STATS_MAP_PIN_PATH --pin-policy $POLICY_MAP_PIN_PATH | complete)
    if $st.exit_code != 0 {
      print -e ($st.stderr | str trim)
      exit $st.exit_code
    }
    print ($st.stdout | str trim)
    return
  }

  let effective_mode = if ($mode | is-not-empty) { $mode } else { $MODE }
  let effective_mmap_mode = if ($mmap_mode | is-not-empty) { $mmap_mode } else { $MMAP_MODE }
  let effective_hw_mask = if ($hw_mask | is-not-empty) { $hw_mask } else { $HW_MASK }
  if ($effective_mode != "audit") and ($effective_mode != "enforce") {
    print -e $"mantle-provenance-lsm: invalid --mode '($effective_mode)' (expected 'audit' or 'enforce')"
    exit 2
  }
  if ($effective_mmap_mode != "audit") and ($effective_mmap_mode != "enforce") {
    print -e $"mantle-provenance-lsm: invalid --mmap-mode '($effective_mmap_mode)' (expected 'audit' or 'enforce')"
    exit 2
  }

  if $refresh_allowlist {
    let count = (refresh-allowlist-file $effective_hw_mask $DIGESTS_FILE_PATH)
    print $"mantle-provenance-lsm: refreshed ($DIGESTS_FILE_PATH) with ($count) digests for hw_mask=($effective_hw_mask)"
  }

  if not (kernel-supports-provenance-lsm) {
    fail-or-noop "kernel lacks BPF LSM ('bpf' in /sys/kernel/security/lsm) or bpf_dynptr_from_file kfunc"
  }

  ensure-bpffs
  activate-lsm $reload $effective_mode $effective_mmap_mode $effective_hw_mask
}
"% in
    {
      output.host = {
        packages = [p.nushell, p."util-linux-bin", p.which],
        tmpfiles = [
          "d /var/lib/mantle-provenance 0755 root root -",
        ],
        files."%{activator_rel}" = {
          text = activator_script,
          mode = "0755",
        },
        units."mantle-provenance-lsm.service" = {
          sections = {
            Unit = {
              Description = "Linux 7.3+ sleepable BPF LSM global execve + mmap(PROT_EXEC) provenance gate (mode=%{cfg.mode}, mmap=%{cfg.mmap_mode}, hw=%{cfg.hw_mask})",
              DefaultDependencies = "no",
              After = ["local-fs.target", "systemd-tmpfiles-setup.service", "binfmt-origin-bpf.service"],
              Before = ["basic.target", "multi-user.target"],
            },
            Service = {
              Type = "oneshot",
              RemainAfterExit = "yes",
              ExecStart = "%{nu_bin} --no-config-file %{activator_abs}",
              ExecReload = "%{nu_bin} --no-config-file %{activator_abs} --reload",
              TimeoutStartSec = "30s",
            },
          },
          wanted_by = ["sysinit.target", "multi-user.target"],
        },
      },
    }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/mantle-provenance-lsm",
        description = "Declarative Linux 7.3+ sleepable BPF LSM bprm_check_security + mmap_file(PROT_EXEC) global provenance gate for /mantle/store/ ELF64 binaries and shared libraries.",
        categories = ["system", "security", "ebpf"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Requires Linux kernel BPF LSM, BTF, bpf_dynptr_from_file, and bpffs mount.",
          },
        ],
      },
      packages = ["nushell", "util-linux-bin=util-linux.bin", "which"],
      roles.host = {
        bpf_object_path | BpfObjectPath | default = "/var/lib/mantle-provenance/mantle_provenance_lsm.bpf.o",
        bpf_link_pin_path | BpfPinPath | default = "/sys/fs/bpf/mantle_provenance_lsm",
        bpf_mmap_link_pin_path | BpfPinPath | default = "/sys/fs/bpf/mantle_provenance_mmap_lsm",
        stats_map_pin_path | BpfPinPath | default = "/sys/fs/bpf/mantle_provenance_stats",
        policy_map_pin_path | BpfPinPath | default = "/sys/fs/bpf/mantle_provenance_policy",
        digests_map_pin_path | BpfPinPath | default = "/sys/fs/bpf/mantle_provenance_digests",
        digests_file_path | OptionalAbsPath | default = "/var/lib/mantle-provenance/trusted-digests.txt",
        loader_bin | OptionalAbsPath | default = "/var/lib/mantle-provenance/mantle-provenance-lsm-load",
        mode | ProvenanceMode | default = "audit",
        mmap_mode | ProvenanceMode | default = "audit",
        hw_mask | HwMask | default = "any",
        require_allowlist | Bool | default = false,
        require_lsm | Bool | default = false,
      },
    },
    impl = host_impl,
    tests =
      let mock_pkgs = {
        nushell = "/nix/store/00000000000000000000000000000000-nushell-0.116.1",
        "util-linux-bin" = "/nix/store/00000000000000000000000000000000-util-linux-2.42.4-bin",
        which = "/mantle/store/00000000000000000000000000000000-which-2.25",
      }
      in
      let base_settings = {
        bpf_object_path | default = "/var/lib/mantle-provenance/mantle_provenance_lsm.bpf.o",
        bpf_link_pin_path | default = "/sys/fs/bpf/mantle_provenance_lsm",
        bpf_mmap_link_pin_path | default = "/sys/fs/bpf/mantle_provenance_mmap_lsm",
        stats_map_pin_path | default = "/sys/fs/bpf/mantle_provenance_stats",
        policy_map_pin_path | default = "/sys/fs/bpf/mantle_provenance_policy",
        digests_map_pin_path | default = "/sys/fs/bpf/mantle_provenance_digests",
        digests_file_path | default = "/var/lib/mantle-provenance/trusted-digests.txt",
        loader_bin | default = "/var/lib/mantle-provenance/mantle-provenance-lsm-load",
        mode | default = "audit",
        mmap_mode | default = "audit",
        hw_mask | default = "any",
        require_allowlist | default = false,
        require_lsm | default = false,
      }
      in
      let out_audit =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-provenance-lsm",
              role_name = 'host,
              instance_name = "mantle-provenance-lsm",
              machine_name = "aspen2",
              settings = base_settings,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out_enforce =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-provenance-lsm",
              role_name = 'host,
              instance_name = "mantle-provenance-lsm",
              machine_name = "aspen2",
              settings = base_settings & { mode = "enforce", mmap_mode = "enforce", hw_mask = "tpm2", require_lsm = true },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let svc = out_audit.host.units."mantle-provenance-lsm.service".sections.Service in
      let act = out_audit.host.files."mantle-provenance/activate-mantle-provenance-lsm.nu" in
      let act_enforce = out_enforce.host.files."mantle-provenance/activate-mantle-provenance-lsm.nu" in
      [
        svc.Type == "oneshot",
        svc.RemainAfterExit == "yes",
        std.string.contains "/etc/mantle-provenance/activate-mantle-provenance-lsm.nu" svc.ExecStart,
        std.string.contains "--reload" svc.ExecReload,
        act.mode == "0755",
        std.string.contains "const MODE = \"audit\"" act.text,
        std.string.contains "const MMAP_MODE = \"audit\"" act.text,
        std.string.contains "const HW_MASK = \"any\"" act.text,
        std.string.contains "const REQUIRE_LSM = false" act.text,
        std.string.contains "/sys/fs/bpf/mantle_provenance_lsm" act.text,
        std.string.contains "/sys/fs/bpf/mantle_provenance_mmap_lsm" act.text,
        std.string.contains "/sys/fs/bpf/mantle_provenance_stats" act.text,
        std.string.contains "/sys/fs/bpf/mantle_provenance_policy" act.text,
        std.string.contains "/sys/fs/bpf/mantle_provenance_digests" act.text,
        std.string.contains "/sys/kernel/security/lsm" act.text,
        std.string.contains "bpf_dynptr_from_file" act.text,
        std.string.contains "--stats" act.text,
        std.string.contains "const MODE = \"enforce\"" act_enforce.text,
        std.string.contains "const MMAP_MODE = \"enforce\"" act_enforce.text,
        std.string.contains "const HW_MASK = \"tpm2\"" act_enforce.text,
        std.string.contains "const REQUIRE_LSM = true" act_enforce.text,
        std.array.elem "d /var/lib/mantle-provenance 0755 root root -" out_audit.host.tmpfiles,
        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { mode = "permissive" }))
          "audit",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { mmap_mode = "permissive" }))
          "mmap_mode",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { hw_mask = "bogus_hw" }))
          "hw_mask",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { bpf_object_path = "/var/lib/mantle-provenance/bad.o" }))
          ".bpf.o",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { bpf_link_pin_path = "/tmp/mantle_provenance_lsm" }))
          "/sys/fs/bpf/",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { bpf_mmap_link_pin_path = "/tmp/mmap" }))
          "/sys/fs/bpf/",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { stats_map_pin_path = "/var/run/stats" }))
          "/sys/fs/bpf/",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { bpf_link_pin_path = "/sys/fs/bpf/mantle_provenance_stats" }))
          "distinct",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { loader_bin = "/var/lib/../etc/passwd" }))
          "loader_bin",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
