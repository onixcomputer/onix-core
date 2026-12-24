# Declarative OnixOS service module for Pillar 8: Hardware-Rooted TPM2 /
# Apple Silicon m1n1 Attestation & Ephemeral UCAN Credential Guard
# (`mantle-hw-attest`).
#
# Enforces `HardwareAttestedCredential` and `ContractDerivedSandbox` at Nickel
# compile time via `onixos/lib/future-stack-contracts.ncl`, materializes
# `/etc/mantle-hw-attest/config.json` and pure-Nushell
# `/etc/mantle-hw-attest/attest.nu`, and runs `mantle-hw-attest.service`
# (`Type=oneshot`, `RemainAfterExit=yes`, `UMask=0077`) to:
#   1. Verify `/run` is backed by ephemeral `tmpfs`/`ramfs`.
#   2. Probe real host hardware root of trust:
#      - x86_64 TPM2 (`/dev/tpmrm0`, `/sys/class/tpm/tpm0/tpm_version_major`,
#        `/sys/class/tpm/tpm0/pcr-sha256/0`, `/sys/kernel/security/lsm`,
#        boot ID, current generation path)
#      - aarch64 Apple Silicon m1n1 (`/proc/device-tree/compatible`, hashed
#        `/proc/device-tree/serial-number` — NEVER printed raw!,
#        `/sys/kernel/security/lsm`, `/proc/cmdline` boot generation)
#      - or explicit `software_fallback_audit` when hardware root is absent
#        and `require_hw_root = false`.
#   3. Hash canonical measurements with BLAKE3 (`b3sum`/`mantle` with built-in
#      Nushell SHA-256 fallback) and atomically emit `0600`
#      `/run/mantle-hw-attest/attestation.v1.json`.
#   4. Verify zero static `.ucan` tokens exist outside `/run/`.
#
# Pure Nickel + pure Nushell (zero Python, zero POSIX/sh, zero POSIX coreutils).
fun onix =>
  let future = import "../lib/future-stack-contracts.ncl" in

  let is_clean_audit_dir = fun s =>
    future.is_clean_abs_path s
    && s != "/"
    && !(std.string.is_match "^/run(/|$)" s)
  in

  let _extract_cred_config = fun cfg =>
    {
      hw_root_kind = cfg.hw_root_kind,
      credential_dir = cfg.credential_dir,
      max_ucan_ttl_secs = cfg.max_ucan_ttl_secs,
      require_ephemeral_ramfs = cfg.require_ephemeral_ramfs,
    }
  in

  let _hw_root_kind_to_string = fun kind =>
    kind
    |> match {
      'tpm2 => "tpm2",
      'apple_m1n1 => "apple_m1n1",
      'software_fallback_audit => "software_fallback_audit",
    }
  in

  let _runtime_dir_rel = fun credential_dir =>
    # credential_dir is validated to match ^/run/[A-Za-z0-9._/-]+$
    std.string.substring 5 (std.string.length credential_dir) credential_dir
  in

  let _validate_settings_impl = fun value =>
    future.validate_hardware_attested_credential (_extract_cred_config value)
    |> match {
      'Error e => 'Error e,
      'Ok =>
        if !(std.is_array value.audit_static_ucan_dirs)
        || !(std.array.all is_clean_audit_dir value.audit_static_ucan_dirs) then
          'Error {
            message = "mantle-hw-attest: audit_static_ucan_dirs entries must be clean non-root absolute paths outside /run/",
          }
        else
          future.validate_rw_paths [value.credential_dir],
    }
  in

  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let cred = (_extract_cred_config cfg) | future.HardwareAttestedCredential in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let attest_rel = "mantle-hw-attest/attest.nu" in
    let attest_abs = "/etc/%{attest_rel}" in
    let config_rel = "mantle-hw-attest/config.json" in
    let config_abs = "/etc/%{config_rel}" in
    let attestation_file_path = "%{cred.credential_dir}/attestation.v1.json" in
    let runtime_dir = _runtime_dir_rel cred.credential_dir in
    let hw_kind_str = _hw_root_kind_to_string cred.hw_root_kind in

    let config_doc = {
      schema = "mantle.hw-attest-config.v1",
      hw_root_kind = hw_kind_str,
      credential_dir = cred.credential_dir,
      attestation_path = attestation_file_path,
      max_ucan_ttl_secs = cred.max_ucan_ttl_secs,
      require_ephemeral_ramfs = cred.require_ephemeral_ramfs,
      require_hw_root = cfg.require_hw_root,
      audit_static_ucan_dirs = cfg.audit_static_ucan_dirs,
      fail_on_static_ucan = cfg.fail_on_static_ucan,
    }
    in
    let config_json = std.serialize 'Json config_doc in

    let require_hw_lit = if cfg.require_hw_root then "true" else "false" in
    let fail_static_ucan_lit = if cfg.fail_on_static_ucan then "true" else "false" in
    let require_ramfs_lit = if cred.require_ephemeral_ramfs then "true" else "false" in

    let attest_script = m%%"
#!%%{nu_bin}
# Pure-Nushell Pillar 8 hardware-rooted attestor (TPM2 / Apple Silicon m1n1)
# and static UCAN leakage auditor.
# Managed declaratively by OnixOS service `mantle-hw-attest`.
# Zero Python, zero POSIX/sh, zero POSIX coreutils.

const CONFIG_PATH = "%%{config_abs}"
const EXPECTED_HW_ROOT = "%%{hw_kind_str}"
const CREDENTIAL_DIR = "%%{cred.credential_dir}"
const DEFAULT_ATTESTATION_PATH = "%%{attestation_file_path}"
const MAX_UCAN_TTL_SECS = %%{std.to_string cred.max_ucan_ttl_secs}
const REQUIRE_EPHEMERAL_RAMFS = %%{require_ramfs_lit}
const REQUIRE_HW_ROOT = %%{require_hw_lit}
const FAIL_ON_STATIC_UCAN = %%{fail_static_ucan_lit}

def read-text-clean [p: string]: nothing -> string {
  if not ($p | path exists) {
    return ""
  }
  try {
    open --raw $p | decode utf-8 | str replace --all (char nul) " " | str trim
  } catch {
    ""
  }
}

def read-dt-compatible [p: string]: nothing -> string {
  if not ($p | path exists) {
    return ""
  }
  try {
    open --raw $p
    | decode utf-8
    | str replace --all (char nul) ","
    | str trim --char ","
  } catch {
    ""
  }
}

def resolve-b3sum []: nothing -> string {
  let on_path = (which b3sum | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  if ("/run/current-system/sw/bin/b3sum" | path exists) {
    return "/run/current-system/sw/bin/b3sum"
  }
  let hits = (try { glob "/mantle/store/*-b3sum-*/bin/b3sum" | sort } catch { [] })
  if ($hits | is-not-empty) {
    return ($hits | last)
  }
  let nix_hits = (try { glob "/nix/store/*-b3sum-*/bin/b3sum" | sort } catch { [] })
  if ($nix_hits | is-not-empty) {
    return ($nix_hits | last)
  }
  ""
}

def compute-digest [payload: string]: nothing -> record {
  let b3_bin = (resolve-b3sum)
  if ($b3_bin | is-not-empty) {
    let res = (try { $payload | ^$b3_bin --no-names | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
    if $res.exit_code == 0 {
      let hex = ($res.stdout | str trim | str lowercase)
      if ($hex =~ '^[0-9a-f]{64}$') {
        return { algo: "blake3", hex: $hex }
      }
    }
  }
  let mantle_bin = (which mantle | get -o 0.path | default "")
  if ($mantle_bin | is-not-empty) and ($mantle_bin | path exists) {
    let res = (try { $payload | ^$mantle_bin hash --blake3 | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
    if $res.exit_code == 0 {
      let hex = ($res.stdout | str trim | str lowercase)
      if ($hex =~ '^[0-9a-f]{64}$') {
        return { algo: "blake3", hex: $hex }
      }
    }
  }
  {
    algo: "sha256_fallback"
    hex: ($payload | hash sha256 | str lowercase)
  }
}

def check-run-ephemeral-fs []: nothing -> record {
  if not ("/proc/mounts" | path exists) {
    return { verified: false, fs_type: "unknown", mount_point: "/run" }
  }
  let lines = (try { open --raw /proc/mounts | lines } catch { [] })
  mut fs_type = "unknown"
  for line in $lines {
    let cols = ($line | split row " ")
    if ($cols | length) >= 3 and ($cols.1 == "/run") {
      $fs_type = $cols.2
    }
  }
  let ok = ($fs_type in ["tmpfs", "ramfs"])
  { verified: $ok, fs_type: $fs_type, mount_point: "/run" }
}

def extract-cmdline-generation [cmdline: string]: nothing -> string {
  let hits = (try {
    $cmdline | parse -r '(?P<gen>(?:init|systemConfig)=[^\s]+)'
  } catch { [] })
  if ($hits | is-empty) {
    ""
  } else {
    $hits | get gen | str join " "
  }
}

def audit-static-ucan-tokens [dirs: list<string>]: nothing -> list<string> {
  mut found = []
  for d in $dirs {
    if ($d | str starts-with "/run") or (not ($d | path exists)) {
      continue
    }
    let hits = (try {
      glob $"($d)/*.ucan"
      | append (glob $"($d)/*/*.ucan")
      | append (glob $"($d)/*/*/*.ucan")
    } catch { [] })
    for h in $hits {
      if not ($h | str starts-with "/run/") {
        $found = ($found | append $h)
      }
    }
  }
  $found | uniq | sort
}

def write-attestation-atomic [out_path: string, doc: record]: nothing -> nothing {
  let parent = ($out_path | path dirname)
  mkdir $parent
  let tmp = $"($out_path).tmp.(random uuid)"
  ($doc | to json --indent 2) | save --force $tmp
  mv -f $tmp $out_path
}

def main [
  --output: string  # Optional override output path (must still be under /run/ unless dry-run)
  --dry-run         # Print attestation JSON to stdout without failing on non-/run output path
]: nothing -> nothing {
  let out_path = if ($output != null) and ($output | str trim | is-not-empty) { $output } else { $DEFAULT_ATTESTATION_PATH }
  if (not $dry_run) and (not ($out_path | str starts-with "/run/")) {
    print -e $"mantle-hw-attest: FATAL output path '($out_path)' must reside under /run/ tmpfs/ramfs"
    exit 1
  }

  let run_fs = (check-run-ephemeral-fs)
  if $REQUIRE_EPHEMERAL_RAMFS and (not $run_fs.verified) {
    print -e $"mantle-hw-attest: FATAL /run is mounted as '($run_fs.fs_type)', expected tmpfs/ramfs"
    exit 1
  }

  let cfg = if ($CONFIG_PATH | path exists) {
    try { open $CONFIG_PATH } catch { {} }
  } else {
    {}
  }
  let audit_dirs = ($cfg.audit_static_ucan_dirs? | default ["/etc", "/var/lib/kiln-mantle", "/var/lib/mantle-ca", "/root"])

  let arch = $nu.os-info.arch
  let boot_id = (read-text-clean "/proc/sys/kernel/random/boot_id")
  let lsm = (read-text-clean "/sys/kernel/security/lsm")
  let cmdline = (read-text-clean "/proc/cmdline")
  let cmdline_gen = (extract-cmdline-generation $cmdline)
  let current_generation = (try {
    if ("/run/current-system" | path exists) {
      "/run/current-system" | path expand
    } else if ("/run/onixos/current-generation" | path exists) {
      "/run/onixos/current-generation" | path expand
    } else {
      $cmdline_gen
    }
  } catch { $cmdline_gen })

  # Probe real host hardware root of trust:
  # 1. x86_64 TPM2 (/dev/tpmrm0 + /sys/class/tpm/tpm0/*)
  # 2. aarch64 Apple Silicon m1n1 (/proc/device-tree/compatible + hashed serial-number)
  # 3. Graceful software_fallback_audit (unless require_hw_root=true)
  let tpm_dev_exists = ("/dev/tpmrm0" | path exists)
  let tpm_ver_major = (read-text-clean "/sys/class/tpm/tpm0/tpm_version_major")
  let tpm_pcr0_raw = (read-text-clean "/sys/class/tpm/tpm0/pcr-sha256/0")

  let dt_compat = (read-dt-compatible "/proc/device-tree/compatible")
  let is_apple_dt = (($dt_compat | str lowercase) | str contains "apple")

  mut hw_detected = "software_fallback_audit"
  mut hw_evidence = {}

  if $tpm_dev_exists or ($tpm_ver_major == "2") {
    $hw_detected = "tpm2"
    let pcr0_hash = if ($tpm_pcr0_raw | is-not-empty) {
      (compute-digest $tpm_pcr0_raw).hex
    } else {
      ""
    }
    $hw_evidence = {
      tpm_device: "/dev/tpmrm0"
      tpm_device_present: $tpm_dev_exists
      tpm_version_major: (if ($tpm_ver_major | is-not-empty) { $tpm_ver_major } else { "unknown" })
      pcr_sha256_0_readable: ($tpm_pcr0_raw | is-not-empty)
      pcr_sha256_0_digest: $pcr0_hash
    }
  } else if $is_apple_dt {
    $hw_detected = "apple_m1n1"
    # Read /proc/device-tree/serial-number and hash immediately; NEVER print or persist raw value.
    let serial_hashed = if ("/proc/device-tree/serial-number" | path exists) {
      let s_raw = (read-text-clean "/proc/device-tree/serial-number")
      if ($s_raw | is-not-empty) {
        (compute-digest $"apple-m1n1-serial:($s_raw)")
      } else {
        { algo: "none", hex: "" }
      }
    } else {
      { algo: "none", hex: "" }
    }
    $hw_evidence = {
      device_tree_compatible: $dt_compat
      serial_number_present: ($serial_hashed.hex | is-not-empty)
      serial_number_hash_algo: $serial_hashed.algo
      serial_number_hash: $serial_hashed.hex
      boot_cmdline_generation: $cmdline_gen
    }
  } else {
    $hw_detected = "software_fallback_audit"
    $hw_evidence = {
      reason: "neither /dev/tpmrm0 (TPM2) nor Apple Silicon /proc/device-tree/compatible detected"
      boot_cmdline_generation: $cmdline_gen
    }
  }

  let measurement_payload = ({
    schema: "mantle.hw-measurement.v1"
    arch: $arch
    hw_root_detected: $hw_detected
    boot_id: $boot_id
    lsm: $lsm
    current_generation: $current_generation
    hw_evidence: $hw_evidence
  } | to json --raw)

  let digest = (compute-digest $measurement_payload)
  let static_ucan_violations = (audit-static-ucan-tokens $audit_dirs)
  let zero_static_ucan = ($static_ucan_violations | is-empty)

  let hw_root_ok = if $REQUIRE_HW_ROOT {
    $hw_detected != "software_fallback_audit"
  } else {
    true
  }

  let attestation_doc = {
    schema: "mantle.hw-attestation.v1"
    timestamp_utc: (date now | format date "%Y-%m-%dT%H:%M:%SZ")
    arch: $arch
    hw_root_configured: $EXPECTED_HW_ROOT
    hw_root_detected: $hw_detected
    hw_root_verified: $hw_root_ok
    hash_algorithm: $digest.algo
    attestation_digest: $digest.hex
    boot_id: $boot_id
    lsm: $lsm
    current_generation: $current_generation
    credential_dir: $CREDENTIAL_DIR
    max_ucan_ttl_secs: $MAX_UCAN_TTL_SECS
    ephemeral_ramfs: $run_fs
    zero_static_ucan_outside_run: $zero_static_ucan
    static_ucan_violations: $static_ucan_violations
    hw_evidence: $hw_evidence
  }

  if $dry_run {
    print ($attestation_doc | to json --indent 2)
  } else {
    write-attestation-atomic $out_path $attestation_doc
    print $"mantle-hw-attest: emitted ($hw_detected) attestation [($digest.algo)=($digest.hex | str substring 0..16)...] -> ($out_path)"
  }

  if not $hw_root_ok {
    print -e $"mantle-hw-attest: FATAL [require_hw_root=true] hardware root of trust absent \(detected=($hw_detected)\)"
    exit 1
  }
  if $FAIL_ON_STATIC_UCAN and (not $zero_static_ucan) {
    print -e $"mantle-hw-attest: FATAL found static UCAN token\(s\) outside /run/: ($static_ucan_violations | str join ', ')"
    exit 1
  }
}
"%% in

    let sandbox_directives =
      future.derive_systemd_sandbox {
        read_write_paths = [cred.credential_dir],
        read_only_paths = [
          "/etc/mantle-hw-attest",
          "-/sys/class/tpm",
          "-/sys/kernel/security",
          "-/proc/device-tree",
        ],
        private_devices = false,
        umask = "0077",
      }
    in
    let service_section =
      (
        sandbox_directives
        & {
          Type = "oneshot",
          RemainAfterExit = "yes",
          RuntimeDirectory = runtime_dir,
          RuntimeDirectoryMode = "0700",
          DevicePolicy = "closed",
          DeviceAllow = ["/dev/tpmrm0 r", "char-tpm r"],
          ExecStart = "%{nu_bin} --no-config-file %{attest_abs}",
          TimeoutStartSec = "30s",
        }
      ) | future.ContractDerivedSandbox
    in

    {
      output.host = {
        packages = [p.nushell],
        tmpfiles = [
          "d %{cred.credential_dir} 0700 root root -",
        ],
        files."%{config_rel}" = {
          text = config_json,
          mode = "0644",
        },
        files."%{attest_rel}" = {
          text = attest_script,
          mode = "0755",
        },
        units."mantle-hw-attest.service" = {
          sections = {
            Unit = {
              Description = "Mantle Pillar 8 hardware-rooted attestation (%{hw_kind_str}) & ephemeral UCAN guard",
              After = ["local-fs.target", "systemd-tmpfiles-setup.service"],
              Before = ["multi-user.target"],
            },
            Service = service_section,
          },
          wanted_by = ["multi-user.target"],
        },
      },
    }
  in

  ({
    interface = {
      manifest = {
        name = "onix-core/mantle-hw-attest",
        description = "Declarative Pillar 8 hardware-rooted TPM2 / Apple Silicon m1n1 attestor enforcing HardwareAttestedCredential and ContractDerivedSandbox at compile time.",
        categories = ["system", "security", "attestation", "tpm2", "apple-silicon"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Probes Linux TPM2 sysfs/dev or Apple Silicon m1n1 device-tree and emits 0600 tmpfs/ramfs attestation under /run/.",
          },
        ],
      },
      packages = ["nushell"],
      roles.host = {
        hw_root_kind | future.HwRootKind | default = 'tpm2,
        credential_dir | future.EphemeralRunDir | default = "/run/mantle-hw-attest",
        max_ucan_ttl_secs | future.UcanTtlSecs300 | default = 300,
        require_ephemeral_ramfs | Bool | default = true,
        require_hw_root | Bool | default = false,
        audit_static_ucan_dirs | Array String | default = [
          "/etc",
          "/var/lib/kiln-mantle",
          "/var/lib/mantle-ca",
          "/root",
        ],
        fail_on_static_ucan | Bool | default = true,
      },
    },
    impl = host_impl,
    tests =
      let mock_pkgs = {
        nushell = "/nix/store/00000000000000000000000000000000-nushell-0.116.1",
      }
      in
      let base_settings = {
        hw_root_kind | default = 'tpm2,
        credential_dir | default = "/run/mantle-hw-attest",
        max_ucan_ttl_secs | default = 300,
        require_ephemeral_ramfs | default = true,
        require_hw_root | default = false,
        audit_static_ucan_dirs | default = [
          "/etc",
          "/var/lib/kiln-mantle",
          "/var/lib/mantle-ca",
          "/root",
        ],
        fail_on_static_ucan | default = true,
      }
      in
      let out_tpm2 =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-hw-attest",
              role_name = 'host,
              instance_name = "mantle-hw-attest",
              machine_name = "aspen2",
              settings = base_settings,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out_apple =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-hw-attest",
              role_name = 'host,
              instance_name = "mantle-hw-attest",
              machine_name = "britton-mac-pro",
              system = "aarch64-linux",
              settings =
                base_settings
                & {
                  hw_root_kind = 'apple_m1n1,
                  max_ucan_ttl_secs = 180,
                  require_hw_root = true,
                },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let unit_tpm2 = out_tpm2.host.units."mantle-hw-attest.service" in
      let svc_tpm2 = unit_tpm2.sections.Service in
      let attest_nu = out_tpm2.host.files."mantle-hw-attest/attest.nu" in
      let attest_apple_nu = out_apple.host.files."mantle-hw-attest/attest.nu" in
      let cfg_json = out_tpm2.host.files."mantle-hw-attest/config.json" in
      let parsed_cfg = std.deserialize 'Json cfg_json.text in
      [
        # Unit & ContractDerivedSandbox verification
        svc_tpm2.Type == "oneshot",
        svc_tpm2.RemainAfterExit == "yes",
        future.is_contract_derived_sandbox unit_tpm2,
        svc_tpm2.ProtectSystem == "strict",
        svc_tpm2.ProtectHome == "true",
        svc_tpm2.NoNewPrivileges == "true",
        svc_tpm2.PrivateTmp == "true",
        svc_tpm2.LockPersonality == "true",
        svc_tpm2.RestrictSUIDSGID == "true",
        svc_tpm2.UMask == "0077",
        svc_tpm2.RuntimeDirectory == "mantle-hw-attest",
        svc_tpm2.RuntimeDirectoryMode == "0700",
        svc_tpm2.DevicePolicy == "closed",
        std.array.elem "/run/mantle-hw-attest" svc_tpm2.ReadWritePaths,
        std.string.contains "/etc/mantle-hw-attest/attest.nu" svc_tpm2.ExecStart,
        std.array.elem "d /run/mantle-hw-attest 0700 root root -" out_tpm2.host.tmpfiles,

        # Config JSON & HardwareAttestedCredential checks
        cfg_json.mode == "0644",
        parsed_cfg.schema == "mantle.hw-attest-config.v1",
        parsed_cfg.hw_root_kind == "tpm2",
        parsed_cfg.credential_dir == "/run/mantle-hw-attest",
        parsed_cfg.attestation_path == "/run/mantle-hw-attest/attestation.v1.json",
        parsed_cfg.max_ucan_ttl_secs == 300,
        parsed_cfg.require_ephemeral_ramfs == true,

        # Pure Nushell attestor script checks (TPM2 + Apple Silicon m1n1 + static UCAN audit)
        attest_nu.mode == "0755",
        std.string.contains "/dev/tpmrm0" attest_nu.text,
        std.string.contains "/sys/class/tpm/tpm0/tpm_version_major" attest_nu.text,
        std.string.contains "/sys/class/tpm/tpm0/pcr-sha256/0" attest_nu.text,
        std.string.contains "/proc/device-tree/compatible" attest_nu.text,
        std.string.contains "/proc/device-tree/serial-number" attest_nu.text,
        std.string.contains "/sys/kernel/security/lsm" attest_nu.text,
        std.string.contains "/proc/cmdline" attest_nu.text,
        std.string.contains "attestation.v1.json" attest_nu.text,
        std.string.contains "zero_static_ucan_outside_run" attest_nu.text,
        std.string.contains "const EXPECTED_HW_ROOT = \"apple_m1n1\"" attest_apple_nu.text,
        std.string.contains "const REQUIRE_HW_ROOT = true" attest_apple_nu.text,

        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { credential_dir = "/etc/mantle-hw-attest" }))
          "static/persistent secret storage",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { credential_dir = "/var/lib/mantle-hw-attest" }))
          "static/persistent secret storage",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { credential_dir = "/home/brittonr/creds" }))
          "static/persistent secret storage",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { credential_dir = "/root/creds" }))
          "static/persistent secret storage",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { max_ucan_ttl_secs = 301 }))
          "300",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { require_ephemeral_ramfs = false }))
          "require_ephemeral_ramfs",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { hw_root_kind = 'bogus_hw }))
          "hw_root_kind",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { audit_static_ucan_dirs = ["/run/mantle-ca"] }))
          "outside /run/",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
