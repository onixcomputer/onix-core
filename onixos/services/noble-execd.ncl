# Declarative OnixOS service module for `noble-execd` & `noble-exec` —
# Proof-carrying `.npkg` execution admission daemon, Linux `binfmt_misc` `:npkg:`
# handler registration, and live hardware PKU (`wrpkru` / `SEGV_PKUERR`) probe.
#
# Resolves `noble-execd` and `noble-exec` strictly from `/var/lib/noble-runtime/bin`
# (symlinked into `/mantle/store`) or directly from `/mantle/store/*/bin/`
# (zero `/nix/store` hardcoded paths, zero Bash, zero Python).
#
# Writes an atomic `noble.execd-proof.v1` JSON receipt to `/run/noble-execd/proof.json`
# with `RuntimeDirectoryPreserve = "yes"`.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let ca_contracts = import "../lib/ca-store-contracts.ncl" in
  let is_clean_abs_path = fun s =>
    std.is_string s
    && std.string.length s > 1
    && std.string.is_match "^/[A-Za-z0-9._/-]+$" s
    && !(std.string.contains ".." s)
    && !(std.string.contains "//" s)
    && !(credentials.is_forbidden_secret_path s)
    && !(s == "/nix/store" || std.string.is_match "^/nix/store/" s)
  in
  let is_persistent_dir = fun s =>
    is_clean_abs_path s
    && disk_headroom.parent_dir s != "/"
    && !(s == "/tmp" || std.string.is_match "^/tmp/" s)
    && !(s == "/var/tmp" || std.string.is_match "^/var/tmp/" s)
    && !(s == "/run" || std.string.is_match "^/run/" s)
  in
  let is_runtime_path = fun s =>
    is_clean_abs_path s
    && std.string.is_match "^/run/noble-execd/[A-Za-z0-9._-]+$" s
  in
  let is_binfmt_entry_name = fun s =>
    std.is_string s
    && std.string.length s >= 1
    && std.string.length s <= 64
    && std.string.is_match "^[a-zA-Z0-9._-]+$" s
  in
  let is_fsverity_mode = fun s =>
    std.is_string s && (s == "auto" || s == "required" || s == "off")
  in
  let is_cache_verify_mode = fun s =>
    std.is_string s && (s == "rehash" || s == "trust-immutable")
  in
  let is_octal_mode = fun s =>
    std.is_string s && std.string.is_match "^0?[0-7]{3,4}$" s
  in
  let _validate_settings_impl = fun cfg =>
    if !(ca_contracts.is_mantle_store_prefix cfg.mantle_store_dir) then
      'Error {
        message = "noble-execd: mantle_store_dir '%{cfg.mantle_store_dir}' must satisfy MantleStorePrefix ('/mantle/store')",
      }
    else if !(is_persistent_dir cfg.runtime_bin_dir) then
      'Error {
        message = "noble-execd: runtime_bin_dir '%{cfg.runtime_bin_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_runtime_path cfg.socket_path) then
      'Error {
        message = "noble-execd: socket_path '%{cfg.socket_path}' must be directly under '/run/noble-execd/' without '..'",
      }
    else if !(is_runtime_path cfg.proof_path) then
      'Error {
        message = "noble-execd: proof_path '%{cfg.proof_path}' must be directly under '/run/noble-execd/' without '..'",
      }
    else if cfg.socket_path == cfg.proof_path then
      'Error {
        message = "noble-execd: socket_path and proof_path must be distinct",
      }
    else if !(is_persistent_dir cfg.cache_dir) then
      'Error {
        message = "noble-execd: cache_dir '%{cfg.cache_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run",
      }
    else if !(is_clean_abs_path cfg.pubkey_json) then
      'Error {
        message = "noble-execd: pubkey_json '%{cfg.pubkey_json}' must be a clean absolute path outside /nix/store and /run/secrets",
      }
    else if !(is_binfmt_entry_name cfg.binfmt_entry_name) then
      'Error {
        message = "noble-execd: binfmt_entry_name '%{cfg.binfmt_entry_name}' must be 1..=64 safe chars [a-zA-Z0-9._-]+",
      }
    else if !(is_fsverity_mode cfg.fsverity_mode) then
      'Error {
        message = "noble-execd: fsverity_mode '%{cfg.fsverity_mode}' must be 'auto', 'required', or 'off'",
      }
    else if !(is_cache_verify_mode cfg.cache_verify_mode) then
      'Error {
        message = "noble-execd: cache_verify_mode '%{cfg.cache_verify_mode}' must be 'rehash' or 'trust-immutable'",
      }
    else if !(is_octal_mode cfg.socket_mode) then
      'Error {
        message = "noble-execd: socket_mode '%{cfg.socket_mode}' must be an octal mode string (e.g. '0660' or '0666')",
      }
    else
      'Ok
  in
  let MantleStoreDir = ca_contracts.MantleStorePrefix in
  let PersistentDir = std.contract.from_predicate is_persistent_dir in
  let RuntimePath = std.contract.from_predicate is_runtime_path in
  let CleanAbsPath = std.contract.from_predicate is_clean_abs_path in
  let BinfmtEntryName = std.contract.from_predicate is_binfmt_entry_name in
  let FsVerityMode = std.contract.from_predicate is_fsverity_mode in
  let CacheVerifyMode = std.contract.from_predicate is_cache_verify_mode in
  let OctalMode = std.contract.from_predicate is_octal_mode in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let mount_bin = "%{p."util-linux-bin"}/bin/mount" in
    let mountpoint_bin = "%{p."util-linux-bin"}/bin/mountpoint" in
    let probe_rel = "noble-execd/activate-noble-execd.nu" in
    let probe_abs = "/etc/%{probe_rel}" in
    let run_rel = "noble-execd/run-noble-execd.nu" in
    let run_abs = "/etc/%{run_rel}" in
    let require_ready_lit = if cfg.require_ready then "true" else "false" in
    let require_replayed_lit = if cfg.require_replayed then "true" else "false" in
    let register_binfmt_lit = if cfg.register_binfmt then "true" else "false" in
    let probe_script = m%"
#!%{nu_bin}
# Pure-Nushell activator + hardware PKU & binfmt_misc `:npkg:` probe for `noble-execd`.
# Managed declaratively by OnixOS service `noble-execd`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const SOCKET_PATH = "%{cfg.socket_path}"
const CACHE_DIR = "%{cfg.cache_dir}"
const PUBKEY_JSON = "%{cfg.pubkey_json}"
const PROOF_PATH = "%{cfg.proof_path}"
const BINFMT_ENTRY_NAME = "%{cfg.binfmt_entry_name}"
const REGISTER_BINFMT = %{register_binfmt_lit}
const REQUIRE_READY = %{require_ready_lit}
const MOUNT_BIN = "%{mount_bin}"
const MOUNTPOINT_BIN = "%{mountpoint_bin}"

def discover-noble-bin [bin_name: string]: nothing -> record {
  let staged = $"($RUNTIME_BIN_DIR)/($bin_name)"
  if ($staged | path exists) {
    let real_path = (try { $staged | path expand } catch { $staged })
    if not ($real_path | str starts-with "/nix/store/") {
      return {
        found: true
        path: $staged
        resolved_path: $real_path
        from_mantle_store: ($real_path | str starts-with $"($MANTLE_STORE_DIR)/")
      }
    }
  }
  let hits = (try { glob $"($MANTLE_STORE_DIR)/*/bin/($bin_name)" | sort } catch { [] })
  if ($hits | is-not-empty) {
    let picked = ($hits | last)
    return {
      found: true
      path: $picked
      resolved_path: $picked
      from_mantle_store: true
    }
  }
  {
    found: false
    path: ""
    resolved_path: ""
    from_mantle_store: false
  }
}

def ensure-binfmt-mount []: nothing -> bool {
  let target = "/proc/sys/fs/binfmt_misc"
  let chk = (try { ^$MOUNTPOINT_BIN -q $target | complete } catch { { exit_code: 1 } })
  if $chk.exit_code == 0 {
    return true
  }
  let mnt = (try { ^$MOUNT_BIN -t binfmt_misc binfmt_misc $target | complete } catch { { exit_code: 1 } })
  $mnt.exit_code == 0
}

def register-npkg-binfmt [noble_exec_path: string, reload: bool]: nothing -> record {
  let entry_path = $"/proc/sys/fs/binfmt_misc/($BINFMT_ENTRY_NAME)"
  let reg_path = "/proc/sys/fs/binfmt_misc/register"
  if not $REGISTER_BINFMT {
    return {
      enabled: false
      registered: false
      entry_name: $BINFMT_ENTRY_NAME
      interpreter: $noble_exec_path
      reason: "register_binfmt=false"
    }
  }
  if ($noble_exec_path | is-empty) {
    return {
      enabled: true
      registered: false
      entry_name: $BINFMT_ENTRY_NAME
      interpreter: ""
      reason: "noble-exec binary not staged under runtime_bin_dir or /mantle/store"
    }
  }
  let mounted = (ensure-binfmt-mount)
  if (not $mounted) or (not ($reg_path | path exists)) {
    return {
      enabled: true
      registered: false
      entry_name: $BINFMT_ENTRY_NAME
      interpreter: $noble_exec_path
      reason: "binfmt_misc kernel interface unavailable"
    }
  }
  if ($entry_path | path exists) {
    let existing = (try { open --raw $entry_path } catch { "" })
    if (not $reload) and ($existing | str contains "enabled") and ($existing | str contains $noble_exec_path) {
      return {
        enabled: true
        registered: true
        entry_name: $BINFMT_ENTRY_NAME
        interpreter: $noble_exec_path
        magic: 'NPKG\x01\x00\x00\x00'
        flags: "OC"
        reason: "already_registered"
      }
    }
    try { "-1\n" | save -f $entry_path } catch { }
  }
  let rule = $":($BINFMT_ENTRY_NAME):M::NPKG\\x01\\x00\\x00\\x00::($noble_exec_path):OC\n"
  let reg_ok = (try {
    $rule | save -f $reg_path
    true
  } catch {
    false
  })
  if not $reg_ok {
    return {
      enabled: true
      registered: false
      entry_name: $BINFMT_ENTRY_NAME
      interpreter: $noble_exec_path
      reason: "kernel rejected :npkg: binfmt_misc registration"
    }
  }
  let status_raw = (try { open --raw $entry_path } catch { "" })
  let verified = ($status_raw | str contains "enabled") and ($status_raw | str contains $noble_exec_path)
  {
    enabled: true
    registered: $verified
    entry_name: $BINFMT_ENTRY_NAME
    interpreter: $noble_exec_path
    magic: 'NPKG\x01\x00\x00\x00'
    flags: "OC"
    reason: (if $verified { "registered_active" } else { "verification_failed" })
  }
}

def probe-hardware-pku [arch: string]: nothing -> record {
  let norm_arch = ($arch | str trim | str lowercase)
  if ($norm_arch == "x86_64") or ($norm_arch == "amd64") {
    let cpuinfo = (try { open --raw /proc/cpuinfo | str lowercase } catch { "" })
    let flags_lines = (
      $cpuinfo
      | lines
      | where { |l| $l | str starts-with "flags" }
    )
    let first_flags = if ($flags_lines | is-not-empty) {
      $flags_lines | first | split row ":" | last | str trim | split row " "
    } else {
      []
    }
    let has_pku = ("pku" in $first_flags)
    let has_ospke = ("ospke" in $first_flags)
    let hw_enforced = ($has_pku and $has_ospke)
    {
      arch: "x86_64"
      pku_supported: $hw_enforced
      pku_hardware_enforced: $hw_enforced
      cpu_flag_pku: $has_pku
      cpu_flag_ospke: $has_ospke
      pku_instruction: (if $hw_enforced { "wrpkru" } else { "unavailable" })
      pku_trap_signal: (if $hw_enforced { "SEGV_PKUERR" } else { "none" })
      capability_summary: (if $hw_enforced {
        "x86_64 hardware PKU active (pku+ospke; wrpkru domain isolation + SEGV_PKUERR enforcement)"
      } else {
        "x86_64 CPU or kernel lacks pku+ospke; software W^X isolation fallback"
      })
    }
  } else if ($norm_arch == "aarch64") or ($norm_arch == "arm64") {
    let cpuinfo = (try { open --raw /proc/cpuinfo | str lowercase } catch { "" })
    let feat_lines = (
      $cpuinfo
      | lines
      | where { |l| $l | str starts-with "features" }
    )
    let feats = if ($feat_lines | is-not-empty) {
      $feat_lines | first | split row ":" | last | str trim | split row " "
    } else {
      []
    }
    let has_paca = ("paca" in $feats)
    let has_bti = ("bti" in $feats)
    {
      arch: "aarch64"
      pku_supported: false
      pku_hardware_enforced: false
      cpu_flag_pku: false
      cpu_flag_ospke: false
      aarch64_paca: $has_paca
      aarch64_bti: $has_bti
      pku_instruction: "not_applicable_aarch64"
      pku_trap_signal: "not_applicable_aarch64"
      capability_summary: "honest aarch64 capability report: x86_64 PKU (wrpkru/SEGV_PKUERR) is not implemented on ARM64; enforcing W^X + Lean/Verus PCC + Apple Silicon PAC/BTI where present"
    }
  } else {
    {
      arch: $norm_arch
      pku_supported: false
      pku_hardware_enforced: false
      cpu_flag_pku: false
      cpu_flag_ospke: false
      pku_instruction: "unsupported_arch"
      pku_trap_signal: "unsupported_arch"
      capability_summary: $"honest platform capability report: architecture ($norm_arch) lacks x86_64 PKU"
    }
  }
}

def run-noble-exec-probes [noble_exec_path: string]: nothing -> record {
  if ($noble_exec_path | is-empty) {
    return {
      rsi_eval_ok: false
      snapshot_probe_ok: false
      pku_isolated_domains: 0
      unique_rx_mappings: 0
      rsi_receipt_blake3: ""
      snapshot_probe_blake3: ""
    }
  }
  let rsi = (try { ^$noble_exec_path rsi-eval --rounds 1 --json | complete } catch { { exit_code: 1, stdout: "", stderr: "exec failed" } })
  let rsi_parsed = if $rsi.exit_code == 0 {
    try { $rsi.stdout | from json } catch { null }
  } else {
    null
  }
  let snap = (try {
    with-env { PATH: ($env.PATH | prepend $RUNTIME_BIN_DIR) } {
      ^$noble_exec_path snapshot-clone-probe --json | complete
    }
  } catch { { exit_code: 1, stdout: "", stderr: "exec failed" } })
  let snap_parsed = if $snap.exit_code == 0 {
    try { $snap.stdout | from json } catch { null }
  } else {
    null
  }
  {
    rsi_eval_ok: ($rsi_parsed != null)
    snapshot_probe_ok: ($snap_parsed != null)
    vmm_available: (if $snap_parsed != null { $snap_parsed | get -o vmm_available | default false } else { false })
    vmm_binary_version: (if $snap_parsed != null { $snap_parsed | get -o vmm_binary_version | default "" } else { "" })
    kvm_device_present: (if $snap_parsed != null { $snap_parsed | get -o kvm_device_present | default false } else { false })
    pku_isolated_domains: (if $rsi_parsed != null { $rsi_parsed | get -o tenant_dedup.pku_isolated_domains | default 0 } else { 0 })
    unique_rx_mappings: (if $rsi_parsed != null { $rsi_parsed | get -o tenant_dedup.unique_rx_mappings | default 0 } else { 0 })
    rsi_receipt_blake3: (if $rsi_parsed != null { ($rsi_parsed | get -o receipt_blake3 | default "" | str lowercase) } else { "" })
    snapshot_probe_blake3: (if $snap_parsed != null { ($snap_parsed | get -o probe_blake3 | default "" | str lowercase) } else { "" })
  }
}

def write-proof [payload: record]: nothing -> nothing {
  let parent = ($PROOF_PATH | path dirname)
  mkdir $parent
  let tmp = $"($PROOF_PATH).tmp.($nu.pid)"
  ($payload | to json --indent 2) + "\n" | save --force $tmp
  mv -f $tmp $PROOF_PATH
}

def main [
  --reload # Force re-registration of :npkg: binfmt_misc entry
]: nothing -> nothing {
  let arch = ($nu.os-info.arch | str lowercase)
  let execd_bin = (discover-noble-bin "noble-execd")
  let exec_bin = (discover-noble-bin "noble-exec")
  let binfmt_res = (register-npkg-binfmt $exec_bin.path $reload)
  let pku_res = (probe-hardware-pku $arch)
  let exec_probes = (run-noble-exec-probes $exec_bin.path)
  let ready = ($execd_bin.found and $exec_bin.found and $exec_probes.snapshot_probe_ok)

  let proof = {
    schema: "noble.execd-proof.v1"
    service: "noble-execd"
    arch: $arch
    ready: $ready
    mantle_store_dir: $MANTLE_STORE_DIR
    runtime_bin_dir: $RUNTIME_BIN_DIR
    socket_path: $SOCKET_PATH
    cache_dir: $CACHE_DIR
    pubkey_json: $PUBKEY_JSON
    pubkey_staged: ($PUBKEY_JSON | path exists)
    noble_execd_bin: $execd_bin
    noble_exec_bin: $exec_bin
    binfmt_misc: $binfmt_res
    pku_probe: $pku_res
    exec_probes: $exec_probes
    generated_at_utc: (date now | date to-timezone utc | format date '%Y-%m-%dT%H:%M:%SZ')
  }
  write-proof $proof
  print $"noble-execd: wrote ($PROOF_PATH) [arch=($arch), ready=($ready), pku_supported=($pku_res.pku_supported), binfmt_registered=($binfmt_res.registered)]"

  if $REQUIRE_READY and (not $ready) {
    print -e $"noble-execd: FATAL [require_ready=true]: noble-execd/noble-exec binaries or live probes not ready"
    exit 1
  }
}
"% in
    let run_script = m%"
#!%{nu_bin}
# Pure-Nushell `/mantle/store` launcher for persistent `noble-execd` daemon.
# Managed declaratively by OnixOS service `noble-execd`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const SOCKET_PATH = "%{cfg.socket_path}"
const CACHE_DIR = "%{cfg.cache_dir}"
const PUBKEY_JSON = "%{cfg.pubkey_json}"
const FSVERITY_MODE = "%{cfg.fsverity_mode}"
const CACHE_VERIFY_MODE = "%{cfg.cache_verify_mode}"
const SOCKET_MODE = "%{cfg.socket_mode}"
const REQUIRE_REPLAYED = %{require_replayed_lit}

def resolve-execd-bin []: nothing -> string {
  let staged = $"($RUNTIME_BIN_DIR)/noble-execd"
  if ($staged | path exists) {
    let real_path = (try { $staged | path expand } catch { $staged })
    if not ($real_path | str starts-with "/nix/store/") {
      return $staged
    }
  }
  let hits = (try { glob $"($MANTLE_STORE_DIR)/*/bin/noble-execd" | sort } catch { [] })
  if ($hits | is-not-empty) {
    return ($hits | last)
  }
  error make { msg: $"FAIL-CLOSED: noble-execd binary not found in ($RUNTIME_BIN_DIR) or ($MANTLE_STORE_DIR)" }
  ""
}

def main [] {
  let bin = (resolve-execd-bin)
  mut args = [
    "--socket" $SOCKET_PATH
    "--cache-dir" $CACHE_DIR
    "--pubkey-json" $PUBKEY_JSON
    "--fsverity" $FSVERITY_MODE
    "--cache-verify" $CACHE_VERIFY_MODE
    "--socket-mode" $SOCKET_MODE
  ]
  if $REQUIRE_REPLAYED {
    $args = ($args | append "--require-replayed")
  }
  exec $bin ...$args
}
"% in
    {
      output.host = {
        packages = [p.nushell, p."util-linux-bin"],
        tmpfiles = [
          "d /var/lib/noble-runtime 0755 root root -",
          "d %{cfg.runtime_bin_dir} 0755 root root -",
          "d %{cfg.cache_dir} 0755 root root -",
          "d /etc/noble-execd 0755 root root -",
        ],
        files = {
          "%{probe_rel}" = {
            text = probe_script,
            mode = "0755",
          },
          "%{run_rel}" = {
            text = run_script,
            mode = "0755",
          },
        },
        units = {
          "noble-execd-probe.service" = {
            sections = {
              Unit = {
                Description = "Noble .npkg binfmt_misc registration & live hardware PKU capability probe",
                After = ["local-fs.target", "systemd-tmpfiles-setup.service"],
                Before = ["noble-execd.service", "multi-user.target"],
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                RuntimeDirectory = "noble-execd",
                RuntimeDirectoryMode = "0755",
                RuntimeDirectoryPreserve = "yes",
                ExecStart = "%{nu_bin} --no-config-file %{probe_abs}",
                ExecReload = "%{nu_bin} --no-config-file %{probe_abs} --reload",
                TimeoutStartSec = "60s",
              },
            },
            wanted_by = ["multi-user.target"],
          },
          "noble-execd.service" = {
            sections = {
              Unit = {
                Description = "Noble .npkg proof-carrying execution admission & verified cache daemon",
                After = ["local-fs.target", "systemd-tmpfiles-setup.service", "noble-execd-probe.service"],
                Wants = ["noble-execd-probe.service"],
                ConditionPathExists = cfg.pubkey_json,
              },
              Service = {
                Type = "simple",
                RuntimeDirectory = "noble-execd",
                RuntimeDirectoryMode = "0755",
                RuntimeDirectoryPreserve = "yes",
                CacheDirectory = "noble-exec",
                CacheDirectoryMode = "0755",
                ExecStart = "%{nu_bin} --no-config-file %{run_abs}",
                Restart = "on-failure",
                RestartSec = "3s",
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                ProtectSystem = "strict",
                ProtectHome = "read-only",
                ReadWritePaths = [cfg.cache_dir, "/run/noble-execd"],
                RestrictAddressFamilies = ["AF_UNIX"],
                SystemCallArchitectures = "native",
              },
            },
            wanted_by = ["multi-user.target"],
          },
        },
      },
    }
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/noble-execd",
        description = "Declarative OnixOS Noble .npkg execution admission daemon, binfmt_misc :npkg: handler registration, and live hardware PKU probe writing /run/noble-execd/proof.json.",
        categories = ["onixos", "noble-lang", "security", "runtime"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Requires Linux binfmt_misc, Unix domain sockets, and CPU PKU/capability probing.",
          },
        ],
      },
      packages = ["nushell", "util-linux-bin=util-linux.bin"],
      roles.host = {
        mantle_store_dir | MantleStoreDir | default = "/mantle/store",
        runtime_bin_dir | PersistentDir | default = "/var/lib/noble-runtime/bin",
        socket_path | RuntimePath | default = "/run/noble-execd/execd.sock",
        proof_path | RuntimePath | default = "/run/noble-execd/proof.json",
        cache_dir | PersistentDir | default = "/var/cache/noble-exec",
        pubkey_json | CleanAbsPath | default = "/etc/noble-execd/root-pubkey.json",
        binfmt_entry_name | BinfmtEntryName | default = "npkg",
        fsverity_mode | FsVerityMode | default = "auto",
        cache_verify_mode | CacheVerifyMode | default = "rehash",
        socket_mode | OctalMode | default = "0660",
        register_binfmt | Bool | default = true,
        require_replayed | Bool | default = false,
        require_ready | Bool | default = false,
      },
    },

    impl = host_impl,

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        nushell = "/mantle/store/00000000000000000000000000000000-nushell-0.116.1",
        "util-linux-bin" = "/mantle/store/00000000000000000000000000000000-util-linux-2.42.4-bin",
      }
      in
      let out =
        (
          host_impl (
            onix.testing.mock_args {
              service = "noble-execd",
              role_name = 'host,
              instance_name = "noble-execd",
              machine_name = "aspen2",
              settings = defaults,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let host = out.host | onix.host.HostOutput in
      let probe_svc = host.units."noble-execd-probe.service".sections.Service in
      let daemon_svc = host.units."noble-execd.service".sections.Service in
      let probe_nu = host.files."noble-execd/activate-noble-execd.nu" in
      let run_nu = host.files."noble-execd/run-noble-execd.nu" in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials out,
        credentials.assert_zero_clan_vars out,
        probe_svc.Type == "oneshot",
        probe_svc.RemainAfterExit == "yes",
        probe_svc.RuntimeDirectory == "noble-execd",
        probe_svc.RuntimeDirectoryPreserve == "yes",
        daemon_svc.Type == "simple",
        daemon_svc.RuntimeDirectory == "noble-execd",
        daemon_svc.RuntimeDirectoryPreserve == "yes",
        probe_nu.mode == "0755",
        run_nu.mode == "0755",
        std.string.contains "/run/noble-execd/proof.json" probe_nu.text,
        std.string.contains "str lowercase" probe_nu.text,
        !(std.string.contains "str downcase" probe_nu.text),
        std.string.contains "SEGV_PKUERR" probe_nu.text,
        std.string.contains "wrpkru" probe_nu.text,
        std.string.contains "aarch64" probe_nu.text,
        std.string.contains "/proc/sys/fs/binfmt_misc/register" probe_nu.text,
        std.string.contains "/mantle/store" probe_nu.text,
        std.string.contains "noble-execd" run_nu.text,
        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/nix/store" }))
          "MantleStorePrefix",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { runtime_bin_dir | force = "/nix/store/bad" }))
          "runtime_bin_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { proof_path | force = "/tmp/proof.json" }))
          "proof_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { fsverity_mode | force = "bogus" }))
          "fsverity_mode",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { cache_verify_mode | force = "none" }))
          "cache_verify_mode",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
