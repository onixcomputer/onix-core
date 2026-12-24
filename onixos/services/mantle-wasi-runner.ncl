# Declarative OnixOS service module for Pillar 7: Capability-Sandboxed WASI
# Component Runner (`mantle-wasi-runner`).
#
# Enforces `WasiComponentPolicy` and `ContractDerivedSandbox` at Nickel compile
# time via `onixos/lib/future-stack-contracts.ncl`, materializes declarative
# `/etc/mantle-wasi/policy.json` and pure-Nushell `/etc/mantle-wasi/run-component.nu`,
# and runs a startup smoke verification (`mantle-wasi-runner.service`,
# `Type=oneshot`, `RemainAfterExit=yes`) that:
#   1. Probes `wasmtime` availability (emitting a graceful readiness report at
#      `/run/mantle-wasi/runner-status.v1.json` when `require_wasmtime = false`,
#      or failing closed when `require_wasmtime = true`).
#   2. Executes a capability-sandboxed WASI module if staged at
#      `/var/lib/mantle-wasi/probe.wasm`, pinning BLAKE3 digest, bounded fuel,
#      bounded linear memory (<= 512 MiB), explicit preopens only, and ZERO
#      ambient host environment inheritance.
#
# Pure Nickel + pure Nushell (zero Python, zero POSIX/sh, zero POSIX coreutils).
fun onix =>
  let future = import "../lib/future-stack-contracts.ncl" in

  let is_optional_abs_path = fun s =>
    std.is_string s && (s == "" || future.is_clean_abs_path s)
  in
  let is_clean_abs_path = future.is_clean_abs_path in
  let is_ephemeral_status_path = fun s =>
    future.is_clean_abs_path s
    && std.string.is_match "^/run/[A-Za-z0-9._/-]+\\.json$" s
    && !(std.string.is_match "^/run/secrets(/|$)" s)
  in

  let _extract_policy = fun cfg =>
    {
      allowed_preopens = cfg.allowed_preopens,
      allow_network = cfg.allow_network,
      inherit_host_env = cfg.inherit_host_env,
      allowed_env_keys = cfg.allowed_env_keys,
      max_fuel = cfg.max_fuel,
      max_memory_mib = cfg.max_memory_mib,
      wasm_blake3 = cfg.wasm_blake3,
    }
  in

  let _validate_settings_impl = fun value =>
    if !(is_optional_abs_path value.wasmtime_bin) then
      'Error {
        message = "mantle-wasi-runner: wasmtime_bin '%{value.wasmtime_bin}' must be empty or a clean absolute path",
      }
    else if !(is_clean_abs_path value.probe_wasm_path) then
      'Error {
        message = "mantle-wasi-runner: probe_wasm_path '%{value.probe_wasm_path}' must be a clean normalized absolute path",
      }
    else if !(is_ephemeral_status_path value.status_path) then
      'Error {
        message = "mantle-wasi-runner: status_path '%{value.status_path}' must be a clean .json path under /run/ (outside /run/secrets)",
      }
    else
      future.validate_wasi_component_policy (_extract_policy value)
      |> match {
        'Error e => 'Error e,
        'Ok => future.validate_rw_paths (["/run/mantle-wasi"] @ value.extra_read_write_paths),
      }
  in

  let OptionalAbsPath = std.contract.from_predicate is_optional_abs_path in
  let CleanAbsPath = std.contract.from_predicate is_clean_abs_path in
  let EphemeralStatusPath = std.contract.from_predicate is_ephemeral_status_path in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let policy = (_extract_policy cfg) | future.WasiComponentPolicy in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let runner_rel = "mantle-wasi/run-component.nu" in
    let runner_abs = "/etc/%{runner_rel}" in
    let policy_rel = "mantle-wasi/policy.json" in
    let policy_abs = "/etc/%{policy_rel}" in

    let policy_doc = {
      schema = "mantle.wasi-policy.v1",
      allowed_preopens = policy.allowed_preopens,
      allow_network = policy.allow_network,
      inherit_host_env = policy.inherit_host_env,
      allowed_env_keys = policy.allowed_env_keys,
      max_fuel = policy.max_fuel,
      max_memory_mib = policy.max_memory_mib,
      wasm_blake3 = policy.wasm_blake3,
      probe_wasm_path = cfg.probe_wasm_path,
      status_path = cfg.status_path,
      require_wasmtime = cfg.require_wasmtime,
      verify_probe_digest = cfg.verify_probe_digest,
    }
    in
    let policy_json = std.serialize 'Json policy_doc in

    let require_wasmtime_lit = if cfg.require_wasmtime then "true" else "false" in
    let verify_digest_lit = if cfg.verify_probe_digest then "true" else "false" in

    let runner_script = m%%"
#!%%{nu_bin}
# Pure-Nushell capability-sandboxed WASI component runner & startup smoke verifier.
# Managed declaratively by OnixOS service `mantle-wasi-runner`.
# Zero Python, zero POSIX/sh, zero POSIX coreutils.

const DEFAULT_POLICY_PATH = "%%{policy_abs}"
const DEFAULT_PROBE_WASM = "%%{cfg.probe_wasm_path}"
const DEFAULT_STATUS_PATH = "%%{cfg.status_path}"
const CONFIGURED_WASMTIME_BIN = "%%{cfg.wasmtime_bin}"
const REQUIRE_WASMTIME = %%{require_wasmtime_lit}
const VERIFY_PROBE_DIGEST = %%{verify_digest_lit}

def resolve-wasmtime []: nothing -> string {
  if ($CONFIGURED_WASMTIME_BIN | is-not-empty) and ($CONFIGURED_WASMTIME_BIN | path exists) {
    return $CONFIGURED_WASMTIME_BIN
  }
  let on_path = (which wasmtime | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  if ("/run/current-system/sw/bin/wasmtime" | path exists) {
    return "/run/current-system/sw/bin/wasmtime"
  }
  let mantle_hits = (try { glob "/mantle/store/*-wasmtime-*/bin/wasmtime" | sort } catch { [] })
  if ($mantle_hits | is-not-empty) {
    return ($mantle_hits | last)
  }
  ""
}

def compute-file-blake3 [file_path: string]: nothing -> record {
  let b3_candidates = [
    (which b3sum | get -o 0.path | default "")
    "/run/current-system/sw/bin/b3sum"
  ]
  | append (try { glob "/mantle/store/*-b3sum-*/bin/b3sum" | sort | reverse } catch { [] })
  | append (try { glob "/nix/store/*-b3sum-*/bin/b3sum" | sort | reverse } catch { [] })
  for cand in $b3_candidates {
    if ($cand | is-not-empty) and ($cand | path exists) {
      let res = (try { ^$cand --no-names $file_path | complete } catch { { exit_code: 1, stdout: "", stderr: "b3sum failed" } })
      if $res.exit_code == 0 {
        let digest = ($res.stdout | str trim | str lowercase)
        if ($digest =~ '^[0-9a-f]{64}$') {
          return { ok: true, algo: "blake3", hex: $digest, error: "" }
        }
      }
    }
  }
  { ok: false, algo: "blake3", hex: "", error: "b3sum unavailable to verify pinned wasm_blake3 digest" }
}

def validate-runtime-policy [policy: record]: nothing -> nothing {
  if ($policy.inherit_host_env? | default false) == true {
    error make { msg: "FAIL-CLOSED: WASI policy violates Pillar 7 (inherit_host_env must be false)" }
  }
  let mem_mib = ($policy.max_memory_mib? | default 0)
  if ($mem_mib < 1) or ($mem_mib > 512) {
    error make { msg: $"FAIL-CLOSED: WASI policy max_memory_mib=($mem_mib) exceeds 1..=512 MiB ceiling" }
  }
  let fuel = ($policy.max_fuel? | default 0)
  if $fuel < 1 {
    error make { msg: $"FAIL-CLOSED: WASI policy max_fuel=($fuel) must be >= 1" }
  }
  for pre in ($policy.allowed_preopens? | default []) {
    if ($pre == "/") or ($pre | str contains "*") or ($pre | str contains "..") {
      error make { msg: $"FAIL-CLOSED: WASI policy rejects forbidden preopen '($pre)'" }
    }
  }
}

def write-status-atomic [status_path: string, doc: record]: nothing -> nothing {
  let parent = ($status_path | path dirname)
  mkdir $parent
  let tmp = $"($status_path).tmp.(random uuid)"
  ($doc | to json --indent 2) | save --force $tmp
  mv -f $tmp $status_path
}

def run-sandboxed-wasm [
  wasmtime_bin: string
  wasm_path: string
  policy: record
  expected_blake3: string
  verify_digest: bool
]: nothing -> record {
  mut digest_hex = ""
  mut digest_verified = false
  if $verify_digest {
    let h = (compute-file-blake3 $wasm_path)
    if not $h.ok {
      return {
        ok: false
        exit_code: 1
        elapsed_ms: 0.0
        digest_verified: false
        observed_blake3: ""
        error: $h.error
      }
    }
    $digest_hex = $h.hex
    if $h.hex != $expected_blake3 {
      return {
        ok: false
        exit_code: 1
        elapsed_ms: 0.0
        digest_verified: false
        observed_blake3: $h.hex
        error: $"BLAKE3 digest mismatch: expected ($expected_blake3), observed ($h.hex)"
      }
    }
    $digest_verified = true
  }

  let max_mem_bytes = (($policy.max_memory_mib | into int) * 1048576)
  mut wt_args = [
    "run"
    "-C" "cache=n"
    "-W" $"fuel=($policy.max_fuel | into string)"
    "-W" $"max-memory-size=($max_mem_bytes)"
    "-S" (if ($policy.allow_network? | default false) { "inherit-network=y" } else { "inherit-network=n" })
  ]

  # Capability allowlist: ONLY explicit preopens declared in policy.allowed_preopens.
  # Ambient host env inheritance is NEVER enabled.
  for pre in ($policy.allowed_preopens? | default []) {
    let host_part = ($pre | split row "::" | first)
    if ($host_part | path exists) {
      $wt_args = ($wt_args | append ["--dir" $pre])
    }
  }

  for env_key in ($policy.allowed_env_keys? | default []) {
    let val = ($env | get -o $env_key)
    if $val != null {
      $wt_args = ($wt_args | append ["--env" $"($env_key)=($val)"])
    }
  }

  $wt_args = ($wt_args | append [$wasm_path])

  let t0 = (date now)
  let res = (try { ^$wasmtime_bin ...$wt_args | complete } catch { { exit_code: 1, stdout: "", stderr: "wasmtime invocation failed" } })
  let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
  {
    ok: ($res.exit_code == 0)
    exit_code: $res.exit_code
    elapsed_ms: $elapsed_ms
    digest_verified: $digest_verified
    observed_blake3: $digest_hex
    stdout_bytes: ($res.stdout | str length)
    error: (if $res.exit_code == 0 { "" } else { ($res.stderr | str trim) })
  }
}

def main [
  wasm_file?: string               # Optional WASI component/module path to execute directly
  --smoke                          # Startup smoke verification mode (used by mantle-wasi-runner.service)
  --policy: string                 # Override policy JSON path
  --status-path: string            # Override status report output path
  --expected-blake3: string        # Override pinned 64-hex BLAKE3 digest for direct execution
]: nothing -> nothing {
  let policy_path = if ($policy != null) and ($policy | str trim | is-not-empty) { $policy } else { $DEFAULT_POLICY_PATH }
  let status_path = if ($status_path != null) and ($status_path | str trim | is-not-empty) { $status_path } else { $DEFAULT_STATUS_PATH }

  if not ($policy_path | path exists) {
    print -e $"mantle-wasi-runner: FATAL missing policy at ($policy_path)"
    exit 1
  }
  let pol = (open $policy_path)
  validate-runtime-policy $pol

  let wasmtime_bin = (resolve-wasmtime)
  let wt_available = ($wasmtime_bin | is-not-empty)
  let wt_version = if $wt_available {
    (try { ^$wasmtime_bin --version | str trim } catch { "unknown" })
  } else {
    ""
  }

  let ts = (date now | format date "%Y-%m-%dT%H:%M:%SZ")
  let arch = $nu.os-info.arch

  if not $wt_available {
    let report = {
      schema: "mantle.wasi-runner-status.v1"
      timestamp_utc: $ts
      arch: $arch
      status: (if $REQUIRE_WASMTIME { "failed_missing_wasmtime" } else { "degraded_no_wasmtime" })
      wasmtime_available: false
      wasmtime_bin: ""
      wasmtime_version: ""
      probe_wasm_path: $DEFAULT_PROBE_WASM
      probe_staged: ($DEFAULT_PROBE_WASM | path exists)
      probe_executed: false
      policy_path: $policy_path
      policy_summary: {
        allowed_preopens: $pol.allowed_preopens
        allow_network: $pol.allow_network
        inherit_host_env: false
        max_fuel: $pol.max_fuel
        max_memory_mib: $pol.max_memory_mib
        wasm_blake3: $pol.wasm_blake3
      }
    }
    write-status-atomic $status_path $report
    if $REQUIRE_WASMTIME or ($wasm_file != null) {
      print -e "mantle-wasi-runner: FATAL wasmtime binary unavailable"
      exit 1
    }
    print $"mantle-wasi-runner: wasmtime unavailable; wrote readiness report to ($status_path)"
    exit 0
  }

  # Direct component execution mode
  if ($wasm_file != null) and ($wasm_file | str trim | is-not-empty) {
    let target = ($wasm_file | path expand)
    if not ($target | path exists) {
      print -e $"mantle-wasi-runner: FATAL wasm component not found: ($target)"
      exit 1
    }
    let pin = if ($expected_blake3 != null) and ($expected_blake3 | str trim | is-not-empty) { $expected_blake3 } else { $pol.wasm_blake3 }
    let run_res = (run-sandboxed-wasm $wasmtime_bin $target $pol $pin $VERIFY_PROBE_DIGEST)
    if not $run_res.ok {
      print -e $"mantle-wasi-runner: execution failed: ($run_res.error)"
      exit $run_res.exit_code
    }
    print ($run_res | to json)
    exit 0
  }

  # Startup smoke verification mode
  let probe_path = ($pol.probe_wasm_path? | default $DEFAULT_PROBE_WASM)
  let probe_staged = ($probe_path | path exists)
  mut probe_executed = false
  mut probe_result: any = null
  mut status_label = "ready_no_probe"

  if $probe_staged {
    let run_res = (run-sandboxed-wasm $wasmtime_bin $probe_path $pol $pol.wasm_blake3 $VERIFY_PROBE_DIGEST)
    $probe_executed = true
    $probe_result = $run_res
    $status_label = (if $run_res.ok { "ok" } else { "probe_failed" })
  }

  let report = {
    schema: "mantle.wasi-runner-status.v1"
    timestamp_utc: $ts
    arch: $arch
    status: $status_label
    wasmtime_available: true
    wasmtime_bin: $wasmtime_bin
    wasmtime_version: $wt_version
    probe_wasm_path: $probe_path
    probe_staged: $probe_staged
    probe_executed: $probe_executed
    probe_result: $probe_result
    policy_path: $policy_path
    policy_summary: {
      allowed_preopens: $pol.allowed_preopens
      allow_network: $pol.allow_network
      inherit_host_env: false
      max_fuel: $pol.max_fuel
      max_memory_mib: $pol.max_memory_mib
      wasm_blake3: $pol.wasm_blake3
    }
  }
  write-status-atomic $status_path $report

  if $status_label == "probe_failed" {
    print -e $"mantle-wasi-runner: FATAL staged WASI probe failed: ($probe_result.error)"
    exit 1
  }
  print $"mantle-wasi-runner: ($status_label) [wasmtime=($wt_version)] -> ($status_path)"
}
"%% in

    let rw_paths = ["/run/mantle-wasi"] @ cfg.extra_read_write_paths in
    let sandbox_directives =
      future.derive_systemd_sandbox {
        read_write_paths = rw_paths,
        read_only_paths = ["/etc/mantle-wasi", "-/var/lib/mantle-wasi"],
        private_devices = true,
        # Wasmtime Cranelift JIT requires W+X mapping when executing WASI modules
        memory_deny_write_execute = false,
        restrict_address_families = if policy.allow_network then "AF_UNIX AF_INET AF_INET6" else "AF_UNIX",
        umask = "0027",
      }
    in
    let service_section =
      (
        sandbox_directives
        & {
          Type = "oneshot",
          RemainAfterExit = "yes",
          RuntimeDirectory = "mantle-wasi",
          RuntimeDirectoryMode = "0755",
          ExecStart = "%{nu_bin} --no-config-file %{runner_abs} --smoke",
          TimeoutStartSec = "30s",
        }
      ) | future.ContractDerivedSandbox
    in

    {
      output.host = {
        packages = [p.nushell],
        tmpfiles = [
          "d /var/lib/mantle-wasi 0755 root root -",
          "d /run/mantle-wasi 0755 root root -",
          "d /run/mantle-wasi/sandbox 0750 root root -",
        ],
        files."%{policy_rel}" = {
          text = policy_json,
          mode = "0644",
        },
        files."%{runner_rel}" = {
          text = runner_script,
          mode = "0755",
        },
        units."mantle-wasi-runner.service" = {
          sections = {
            Unit = {
              Description = "Mantle capability-sandboxed WASI component runner & startup verifier",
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
        name = "onix-core/mantle-wasi-runner",
        description = "Declarative Pillar 7 capability-sandboxed WASI component runner enforcing WasiComponentPolicy and ContractDerivedSandbox at compile time.",
        categories = ["system", "security", "wasi", "sandbox"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Generates systemd contract-derived sandbox unit and Nushell WASI runner for OnixOS hosts.",
          },
        ],
      },
      packages = ["nushell"],
      roles.host = {
        wasmtime_bin | OptionalAbsPath | default = "",
        probe_wasm_path | CleanAbsPath | default = "/var/lib/mantle-wasi/probe.wasm",
        status_path | EphemeralStatusPath | default = "/run/mantle-wasi/runner-status.v1.json",
        require_wasmtime | Bool | default = false,
        verify_probe_digest | Bool | default = true,
        allowed_preopens | Array String | default = ["/run/mantle-wasi/sandbox"],
        allow_network | Bool | default = false,
        inherit_host_env | Bool | default = false,
        allowed_env_keys | Array String | default = [],
        max_fuel | Number | default = 10000000,
        max_memory_mib | Number | default = 128,
        # Default BLAKE3 pin for the minimal 32-byte valid WASI _start no-op probe module;
        # override when staging a custom /var/lib/mantle-wasi/probe.wasm component.
        wasm_blake3 | future.Blake3Hex64 | default = "a2840b47184016de26d91be9d95955d962509723404cf60907961399ccfdf29f",
        extra_read_write_paths | Array String | default = [],
      },
    },
    impl = host_impl,
    tests =
      let mock_pkgs = {
        nushell = "/nix/store/00000000000000000000000000000000-nushell-0.116.1",
      }
      in
      let valid_blake3 = "0d66d411a21e80d93afa1487b002a1867432c04ba1d08dc790d259639f6a69c4" in
      let base_settings = {
        wasmtime_bin | default = "",
        probe_wasm_path | default = "/var/lib/mantle-wasi/probe.wasm",
        status_path | default = "/run/mantle-wasi/runner-status.v1.json",
        require_wasmtime | default = false,
        verify_probe_digest | default = true,
        allowed_preopens | default = ["/run/mantle-wasi/sandbox"],
        allow_network | default = false,
        inherit_host_env | default = false,
        allowed_env_keys | default = [],
        max_fuel | default = 10000000,
        max_memory_mib | default = 128,
        wasm_blake3 | default = valid_blake3,
        extra_read_write_paths | default = [],
      }
      in
      let out_default =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-wasi-runner",
              role_name = 'host,
              instance_name = "mantle-wasi-runner",
              machine_name = "aspen2",
              settings = base_settings,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out_strict =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-wasi-runner",
              role_name = 'host,
              instance_name = "mantle-wasi-runner",
              machine_name = "britton-mac-pro",
              settings =
                base_settings
                & {
                  require_wasmtime = true,
                  max_memory_mib = 256,
                  allowed_preopens = ["/run/mantle-wasi/sandbox", "/var/lib/mantle-wasi/data::/data"],
                },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let unit = out_default.host.units."mantle-wasi-runner.service" in
      let svc = unit.sections.Service in
      let runner = out_default.host.files."mantle-wasi/run-component.nu" in
      let runner_strict = out_strict.host.files."mantle-wasi/run-component.nu" in
      let policy_file = out_default.host.files."mantle-wasi/policy.json" in
      let parsed_policy = std.deserialize 'Json policy_file.text in
      [
        # Unit & ContractDerivedSandbox verification
        svc.Type == "oneshot",
        svc.RemainAfterExit == "yes",
        future.is_contract_derived_sandbox unit,
        svc.ProtectSystem == "strict",
        svc.ProtectHome == "true",
        svc.NoNewPrivileges == "true",
        svc.PrivateTmp == "true",
        svc.LockPersonality == "true",
        svc.RestrictSUIDSGID == "true",
        std.array.elem "/run/mantle-wasi" svc.ReadWritePaths,
        std.string.contains "/etc/mantle-wasi/run-component.nu --smoke" svc.ExecStart,

        # Policy JSON & WasiComponentPolicy verification
        policy_file.mode == "0644",
        parsed_policy.schema == "mantle.wasi-policy.v1",
        future.is_wasi_component_policy parsed_policy,
        parsed_policy.allow_network == false,
        parsed_policy.inherit_host_env == false,
        parsed_policy.max_memory_mib == 128,
        parsed_policy.wasm_blake3 == valid_blake3,

        # Pure Nushell runner script verification
        runner.mode == "0755",
        std.string.contains "/run/mantle-wasi/runner-status.v1.json" runner.text,
        std.string.contains "/var/lib/mantle-wasi/probe.wasm" runner.text,
        std.string.contains "fuel=" runner.text,
        std.string.contains "max-memory-size=" runner.text,
        std.string.contains "const REQUIRE_WASMTIME = false" runner.text,
        std.string.contains "const REQUIRE_WASMTIME = true" runner_strict.text,
        !(std.string.contains "--inherit-env" runner.text),
        std.array.elem "d /var/lib/mantle-wasi 0755 root root -" out_default.host.tmpfiles,

        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { allowed_preopens = ["/"] }))
          "root wildcard '/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { inherit_host_env = true }))
          "ambient host-env inheritance",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { max_memory_mib = 513 }))
          "max_memory_mib",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { wasm_blake3 = "not-a-valid-blake3" }))
          "wasm_blake3",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { extra_read_write_paths = ["/etc"] }))
          "/etc",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { extra_read_write_paths = ["/"] }))
          "root wildcard '/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { status_path = "/var/lib/mantle-wasi/status.json" }))
          "/run/",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
