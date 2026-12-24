# Compile-time Nickel contract library enforcing Future-Stack Pillars 7 & 8
# across OnixOS services at Nickel evaluation time:
#
#   Pillar 7 — WASI Component Sandboxing + Contract-Derived Isolation:
#     - `ContractDerivedSandbox`: validates & derives least-privilege systemd
#       sandbox directives (`ProtectSystem = "strict"`, `ProtectHome`,
#       `NoNewPrivileges`, `PrivateTmp`, `LockPersonality`, `RestrictSUIDSGID`,
#       `SystemCallFilter`, explicit `ReadWritePaths` with compile-time rejection
#       of `/`, `/etc`, `/boot`, `/nix/store`, `/mantle/store`, or `..` traversal).
#     - `WasiComponentPolicy`: validates capability-sandboxed WASI component
#       execution policy (`allowed_preopens`, `allow_network`, `max_fuel`,
#       `max_memory_mib <= 512`, `wasm_blake3` 64-hex pin, compile-time rejection
#       of wildcard `/` preopens and ambient host-environment inheritance).
#
#   Pillar 8 — Hardware-Rooted TPM2 / Apple Silicon Ephemeral UCAN Secrets:
#     - `HardwareAttestedCredential`: validates hardware-rooted ephemeral
#       credential configuration (`hw_root_kind`: `'tpm2 | 'apple_m1n1 |
#       'software_fallback_audit`, `credential_dir` strictly under `/run/`
#       tmpfs/ramfs with compile-time rejection of `/etc/`, `/var/lib/`,
#       `/home/`, `/root/` static secret storage, `max_ucan_ttl_secs <= 300`,
#       `require_ephemeral_ramfs == true`).
#
# Pure Nickel (zero Python, zero POSIX/sh, zero Nix invocations).

let _max_wasi_memory_mib : Number = 512 in
let _max_wasi_fuel : Number = 10000000000 in
let _max_ucan_ttl_secs : Number = 300 in

let _forbidden_rw_roots : Array String = [
  "/",
  "/etc",
  "/boot",
  "/nix/store",
  "/mantle/store",
  "/usr",
  "/bin",
  "/sbin",
  "/lib",
  "/lib64",
]
in

let _forbidden_wasi_preopen_roots : Array String = [
  "/",
  "/etc",
  "/boot",
  "/root",
  "/home",
  "/nix/store",
  "/mantle/store",
  "/proc",
  "/sys",
  "/dev",
  "/run/secrets",
]
in

let _forbidden_static_secret_roots : Array String = [
  "/",
  "/etc",
  "/var/lib",
  "/home",
  "/root",
  "/boot",
  "/nix/store",
  "/mantle/store",
  "/tmp",
  "/run/secrets",
]
in

let _forbidden_wasi_env_keys : Array String = [
  "*",
  "PATH",
  "HOME",
  "USER",
  "SHELL",
  "LD_PRELOAD",
  "LD_LIBRARY_PATH",
  "LD_AUDIT",
  "ENV",
  "BASH_ENV",
]
in

let _default_syscall_filter : Array String = [
  "@system-service",
  "~@privileged",
  "~@mount",
  "~@raw-io",
  "~@reboot",
  "~@swap",
  "~@module",
]
in

let _has_duplicates = fun xs =>
  let unique_count =
    xs
    |> std.array.fold_left
      (fun acc item =>
        let k = std.to_string item in
        if std.record.has_field k acc then acc else std.record.insert k true acc
      )
      {}
    |> std.record.fields
    |> std.array.length
  in
  unique_count != std.array.length xs
in

let _has_path_traversal = fun v =>
  std.is_string v
  && (
    std.string.contains ".." v
    || std.string.is_match "(^|/)\\.\\.(/|$)" v
  )
in

let _is_clean_abs_path = fun v =>
  std.is_string v
  && std.string.length v > 1
  && std.string.is_match "^/[A-Za-z0-9._/+:-]+$" v
  && !(std.string.is_match "/$" v)
  && !(std.string.is_match "//" v)
  && !(std.string.is_match "(^|/)\\.(/|$)" v)
  && !(_has_path_traversal v)
in

let _matches_root_or_child = fun root path =>
  if root == "/" then
    path == "/"
  else
    path == root || std.string.is_match "^%{root}/" path
in

let _strip_optional_systemd_prefix = fun p =>
  if std.is_string p && std.string.is_match "^-/" p then
    std.string.substring 1 (std.string.length p) p
  else
    p
in

let _is_strict_bool_true = fun v =>
  (std.is_bool v && v == true)
  || (std.is_string v && (v == "true" || v == "yes"))
in

let _is_blake3_hex64 = fun v =>
  std.is_string v
  && std.string.length v == 64
  && std.string.is_match "^[0-9a-f]{64}$" v
in

let _is_safe_rw_path = fun raw =>
  if !(std.is_string raw) then
    false
  else
    let p = _strip_optional_systemd_prefix raw in
    if p == "/" then
      false
    else if !(_is_clean_abs_path p) then
      false
    else
      !(_forbidden_rw_roots |> std.array.any (fun root => _matches_root_or_child root p))
in

let _validate_rw_path = fun raw =>
  if !(std.is_string raw) then
    'Error { message = "ContractDerivedSandbox violation: ReadWritePaths entry must be a String" }
  else
    let p = _strip_optional_systemd_prefix raw in
    if _has_path_traversal p then
      'Error {
        message = "ContractDerivedSandbox violation: ReadWritePaths rejects '..' traversal in '%{raw}'",
      }
    else if p == "/" then
      'Error {
        message = "ContractDerivedSandbox violation: ReadWritePaths rejects root wildcard '/'",
      }
    else if _forbidden_rw_roots |> std.array.any (fun root => _matches_root_or_child root p) then
      'Error {
        message = "ContractDerivedSandbox violation: ReadWritePaths rejects forbidden immutable/system path '%{raw}' (cannot grant write access under /, /etc, /boot, /nix/store, /mantle/store, or system dirs)",
      }
    else if !(_is_clean_abs_path p) then
      'Error {
        message = "ContractDerivedSandbox violation: ReadWritePaths entry '%{raw}' must be a clean normalized absolute path without '//', '/./', or trailing '/'",
      }
    else
      'Ok
in

let _validate_rw_paths = fun paths =>
  if !(std.is_array paths) then
    'Error { message = "ContractDerivedSandbox violation: ReadWritePaths must be an Array String" }
  else
    let errors =
      paths
      |> std.array.flat_map (fun p =>
        _validate_rw_path p
        |> match {
          'Ok => [],
          'Error e => [e.message],
        }
      )
    in
    if std.array.length errors > 0 then
      'Error { message = std.array.first errors }
    else if _has_duplicates paths then
      'Error { message = "ContractDerivedSandbox violation: ReadWritePaths contains duplicate entries" }
    else
      'Ok
in

let _is_valid_syscall_token = fun tok =>
  std.is_string tok
  && std.string.length tok >= 2
  && std.string.length tok <= 256
  && tok != "*"
  && tok != "@known"
  && !(std.string.contains "\n" tok)
  && !(std.string.contains ";" tok)
  && std.string.is_match "^(~@|~|@)?[A-Za-z0-9_.:-]+( (~@|~|@)?[A-Za-z0-9_.:-]+)*$" tok
in

let _validate_syscall_filter = fun filter =>
  if std.is_string filter then
    if _is_valid_syscall_token filter then
      'Ok
    else
      'Error {
        message = "ContractDerivedSandbox violation: SystemCallFilter '%{filter}' must be a non-empty bounded systemd syscall filter expression (not '*' or bare '@known')",
      }
  else if std.is_array filter then
    if std.array.length filter == 0 then
      'Error { message = "ContractDerivedSandbox violation: SystemCallFilter must be non-empty" }
    else if !(std.array.all _is_valid_syscall_token filter) then
      'Error {
        message = "ContractDerivedSandbox violation: every SystemCallFilter entry must be a valid bounded systemd syscall group/name",
      }
    else
      'Ok
  else
    'Error {
      message = "ContractDerivedSandbox violation: SystemCallFilter must be a non-empty String or Array String",
    }
in

let _extract_service_section = fun target =>
  if !(std.is_record target) then
    'Error {
      message = "ContractDerivedSandbox violation: expected systemd [Service] record or unit record with sections.Service",
    }
  else if std.record.has_field "sections" target
  && std.is_record target.sections
  && std.record.has_field "Service" target.sections
  && std.is_record target.sections.Service then
    'Ok target.sections.Service
  else
    'Ok target
in

let _validate_contract_derived_sandbox = fun target =>
  _extract_service_section target
  |> match {
    'Error e => 'Error e,
    'Ok svc =>
      if !(std.record.has_field "ProtectSystem" svc)
      || !(std.is_string svc.ProtectSystem)
      || svc.ProtectSystem != "strict" then
        'Error {
          message = "ContractDerivedSandbox violation: ProtectSystem must equal \"strict\"",
        }
      else if !(std.record.has_field "ProtectHome" svc)
      || !(_is_strict_bool_true svc.ProtectHome) then
        'Error {
          message = "ContractDerivedSandbox violation: ProtectHome must be true (or \"true\"/\"yes\")",
        }
      else if !(std.record.has_field "NoNewPrivileges" svc)
      || !(_is_strict_bool_true svc.NoNewPrivileges) then
        'Error {
          message = "ContractDerivedSandbox violation: NoNewPrivileges must be true (or \"true\"/\"yes\")",
        }
      else if !(std.record.has_field "PrivateTmp" svc)
      || !(_is_strict_bool_true svc.PrivateTmp) then
        'Error {
          message = "ContractDerivedSandbox violation: PrivateTmp must be true (or \"true\"/\"yes\")",
        }
      else if !(std.record.has_field "LockPersonality" svc)
      || !(_is_strict_bool_true svc.LockPersonality) then
        'Error {
          message = "ContractDerivedSandbox violation: LockPersonality must be true (or \"true\"/\"yes\")",
        }
      else if !(std.record.has_field "RestrictSUIDSGID" svc)
      || !(_is_strict_bool_true svc.RestrictSUIDSGID) then
        'Error {
          message = "ContractDerivedSandbox violation: RestrictSUIDSGID must be true (or \"true\"/\"yes\")",
        }
      else if !(std.record.has_field "SystemCallFilter" svc) then
        'Error {
          message = "ContractDerivedSandbox violation: missing required SystemCallFilter directive",
        }
      else
        _validate_syscall_filter svc.SystemCallFilter
        |> match {
          'Error e => 'Error e,
          'Ok =>
            if !(std.record.has_field "ReadWritePaths" svc) then
              'Error {
                message = "ContractDerivedSandbox violation: ReadWritePaths must be explicitly declared (use [] for strictly read-only services)",
              }
            else
              _validate_rw_paths svc.ReadWritePaths,
        },
  }
in

let _is_contract_derived_sandbox = fun target =>
  _validate_contract_derived_sandbox target == 'Ok
in

let _ContractDerivedSandbox =
  std.contract.custom (fun label value =>
    _validate_contract_derived_sandbox value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _assert_contract_derived_sandbox = fun target =>
  _validate_contract_derived_sandbox target
  |> match {
    'Ok => true,
    'Error e => std.fail_with e.message,
  }
in

# Derive least-privilege OnixOS `sections.Service` directives (string booleans)
# guaranteed at compile time to satisfy `ContractDerivedSandbox`.
let _derive_systemd_sandbox = fun spec =>
  let rw_paths =
    if std.record.has_field "read_write_paths" spec then
      spec.read_write_paths
    else
      []
  in
  let syscall_filter =
    if std.record.has_field "system_call_filter" spec then
      spec.system_call_filter
    else
      _default_syscall_filter
  in
  let private_devices =
    if std.record.has_field "private_devices" spec then
      if spec.private_devices then "true" else "false"
    else
      "true"
  in
  let umask =
    if std.record.has_field "umask" spec then
      spec.umask
    else
      "0077"
  in
  let cap_bounding =
    if std.record.has_field "capability_bounding_set" spec then
      spec.capability_bounding_set
    else
      ""
  in
  let ro_opt =
    if std.record.has_field "read_only_paths" spec && std.array.length spec.read_only_paths > 0 then
      { ReadOnlyPaths = spec.read_only_paths }
    else
      {}
  in
  let inacc_opt =
    if std.record.has_field "inaccessible_paths" spec && std.array.length spec.inaccessible_paths > 0 then
      { InaccessiblePaths = spec.inaccessible_paths }
    else
      { InaccessiblePaths = ["-/run/secrets"] }
  in
  let mdwe_opt =
    if std.record.has_field "memory_deny_write_execute" spec then
      if spec.memory_deny_write_execute then
        { MemoryDenyWriteExecute = "true" }
      else
        {}
    else
      { MemoryDenyWriteExecute = "true" }
  in
  let af_opt =
    if std.record.has_field "restrict_address_families" spec then
      { RestrictAddressFamilies = spec.restrict_address_families }
    else
      { RestrictAddressFamilies = "AF_UNIX" }
  in
  (
    {
      ProtectSystem = "strict",
      ProtectHome = "true",
      NoNewPrivileges = "true",
      PrivateTmp = "true",
      LockPersonality = "true",
      RestrictSUIDSGID = "true",
      PrivateDevices = private_devices,
      ProtectClock = "true",
      ProtectHostname = "true",
      ProtectKernelLogs = "true",
      ProtectKernelModules = "true",
      ProtectKernelTunables = "true",
      ProtectControlGroups = "true",
      RestrictNamespaces = "true",
      RestrictRealtime = "true",
      CapabilityBoundingSet = cap_bounding,
      SystemCallArchitectures = "native",
      SystemCallFilter = syscall_filter,
      ReadWritePaths = rw_paths,
      UMask = umask,
    }
    & ro_opt
    & inacc_opt
    & mdwe_opt
    & af_opt
  ) | _ContractDerivedSandbox
in

# NixOS `serviceConfig`-compatible boolean variant also satisfying `ContractDerivedSandbox`.
let _derive_nixos_sandbox = fun spec =>
  let rw_paths =
    if std.record.has_field "read_write_paths" spec then
      spec.read_write_paths
    else
      []
  in
  let syscall_filter =
    if std.record.has_field "system_call_filter" spec then
      spec.system_call_filter
    else
      _default_syscall_filter
  in
  {
    ProtectSystem = "strict",
    ProtectHome = true,
    NoNewPrivileges = true,
    PrivateTmp = true,
    LockPersonality = true,
    RestrictSUIDSGID = true,
    SystemCallArchitectures = "native",
    SystemCallFilter = syscall_filter,
    ReadWritePaths = rw_paths,
  } | _ContractDerivedSandbox
in

# ---------------------------------------------------------------------------
# Pillar 7: WASI Component Execution Policy
# ---------------------------------------------------------------------------

let _validate_wasi_preopen = fun entry =>
  if !(std.is_string entry) then
    'Error { message = "WasiComponentPolicy violation: allowed_preopens entry must be a String" }
  else if std.string.contains "*" entry then
    'Error {
      message = "WasiComponentPolicy violation: allowed_preopens rejects wildcard entry '%{entry}'",
    }
  else if _has_path_traversal entry then
    'Error {
      message = "WasiComponentPolicy violation: allowed_preopens rejects '..' traversal in '%{entry}'",
    }
  else
    let parts = std.string.split "::" entry in
    if std.array.length parts > 2 then
      'Error {
        message = "WasiComponentPolicy violation: malformed preopen '%{entry}'; expected '/host/path' or '/host/path::/guest/path'",
      }
    else
      let host_path = std.array.first parts in
      let guest_ok =
        if std.array.length parts == 2 then
          let g = std.array.at 1 parts in
          std.string.length g > 1
          && g != "/"
          && std.string.is_match "^/[A-Za-z0-9._/-]+$" g
          && !(std.string.is_match "//" g)
          && !(std.string.is_match "/$" g)
          && !(_has_path_traversal g)
        else
          true
      in
      if host_path == "/" then
        'Error {
          message = "WasiComponentPolicy violation: allowed_preopens rejects root wildcard '/'",
        }
      else if !(_is_clean_abs_path host_path) then
        'Error {
          message = "WasiComponentPolicy violation: preopen host path '%{host_path}' must be a clean normalized absolute path",
        }
      else if _forbidden_wasi_preopen_roots |> std.array.any (fun root => _matches_root_or_child root host_path) then
        'Error {
          message = "WasiComponentPolicy violation: preopen host path '%{host_path}' targets forbidden host root (/, /etc, /boot, /root, /home, /nix/store, /mantle/store, /proc, /sys, /dev, /run/secrets)",
        }
      else if !guest_ok then
        'Error {
          message = "WasiComponentPolicy violation: preopen guest path in '%{entry}' must be a clean non-root absolute path",
        }
      else
        'Ok
in

let _is_safe_wasi_preopen = fun entry =>
  _validate_wasi_preopen entry == 'Ok
in

let _is_safe_wasi_env_key = fun k =>
  std.is_string k
  && std.string.is_match "^[A-Z][A-Z0-9_]{0,63}$" k
  && !(std.array.elem k _forbidden_wasi_env_keys)
in

let _validate_wasi_component_policy = fun v =>
  if !(std.is_record v) then
    'Error {
      message = "WasiComponentPolicy violation: expected policy record { allowed_preopens, allow_network, max_fuel, max_memory_mib, wasm_blake3 }",
    }
  else if !(std.record.has_field "allowed_preopens" v) || !(std.is_array v.allowed_preopens) then
    'Error {
      message = "WasiComponentPolicy violation: allowed_preopens must be an Array String",
    }
  else
    let preopen_errors =
      v.allowed_preopens
      |> std.array.flat_map (fun p =>
        _validate_wasi_preopen p
        |> match {
          'Ok => [],
          'Error e => [e.message],
        }
      )
    in
    if std.array.length preopen_errors > 0 then
      'Error { message = std.array.first preopen_errors }
    else if _has_duplicates v.allowed_preopens then
      'Error { message = "WasiComponentPolicy violation: allowed_preopens contains duplicate entries" }
    else if !(std.record.has_field "allow_network" v) || !(std.is_bool v.allow_network) then
      'Error { message = "WasiComponentPolicy violation: allow_network must be a Bool" }
    else if std.record.has_field "inherit_host_env" v
    && (!(std.is_bool v.inherit_host_env) || v.inherit_host_env != false) then
      'Error {
        message = "WasiComponentPolicy violation: ambient host-env inheritance is forbidden (inherit_host_env must be false)",
      }
    else if std.record.has_field "inherit_env" v
    && (!(std.is_bool v.inherit_env) || v.inherit_env != false) then
      'Error {
        message = "WasiComponentPolicy violation: ambient host-env inheritance is forbidden (inherit_env must be false)",
      }
    else if std.record.has_field "allowed_env_keys" v
    && (
      !(std.is_array v.allowed_env_keys)
      || !(std.array.all _is_safe_wasi_env_key v.allowed_env_keys)
      || _has_duplicates v.allowed_env_keys
    ) then
      'Error {
        message = "WasiComponentPolicy violation: allowed_env_keys must contain unique safe uppercase keys (rejecting '*', PATH, LD_PRELOAD, LD_LIBRARY_PATH, HOME, USER, SHELL)",
      }
    else if !(std.record.has_field "max_fuel" v)
    || !(std.is_number v.max_fuel)
    || !(std.number.is_integer v.max_fuel)
    || v.max_fuel < 1
    || v.max_fuel > _max_wasi_fuel then
      'Error {
        message = "WasiComponentPolicy violation: max_fuel must be an integer in 1..=%{std.to_string _max_wasi_fuel}",
      }
    else if !(std.record.has_field "max_memory_mib" v)
    || !(std.is_number v.max_memory_mib)
    || !(std.number.is_integer v.max_memory_mib)
    || v.max_memory_mib < 1
    || v.max_memory_mib > _max_wasi_memory_mib then
      'Error {
        message = "WasiComponentPolicy violation: max_memory_mib must be an integer in 1..=%{std.to_string _max_wasi_memory_mib}",
      }
    else if !(std.record.has_field "wasm_blake3" v) || !(_is_blake3_hex64 v.wasm_blake3) then
      'Error {
        message = "WasiComponentPolicy violation: wasm_blake3 must be a 64-character lowercase hex BLAKE3 digest pin",
      }
    else
      'Ok
in

let _is_wasi_component_policy = fun v =>
  _validate_wasi_component_policy v == 'Ok
in

let _WasiComponentPolicy =
  std.contract.custom (fun label value =>
    _validate_wasi_component_policy value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _Blake3Hex64 =
  std.contract.custom (fun label value =>
    if _is_blake3_hex64 value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "Blake3Hex64 violation: expected 64 lowercase hex characters ^[0-9a-f]{64}$"
      |> std.contract.blame
  )
in

# ---------------------------------------------------------------------------
# Pillar 8: Hardware-Rooted TPM2 / Apple Silicon Ephemeral UCAN Credentials
# ---------------------------------------------------------------------------

let _HwRootKind = [| 'tpm2, 'apple_m1n1, 'software_fallback_audit |] in

let _is_hw_root_kind = fun v =>
  std.is_enum v
  && (v == 'tpm2 || v == 'apple_m1n1 || v == 'software_fallback_audit)
in

let _validate_ephemeral_run_dir = fun dir =>
  if !(std.is_string dir) then
    'Error {
      message = "HardwareAttestedCredential violation: credential_dir must be a String path under /run/",
    }
  else if _has_path_traversal dir then
    'Error {
      message = "HardwareAttestedCredential violation: credential_dir rejects '..' traversal in '%{dir}'",
    }
  else if _forbidden_static_secret_roots |> std.array.any (fun root => _matches_root_or_child root dir) then
    'Error {
      message = "HardwareAttestedCredential violation: credential_dir '%{dir}' rejects static/persistent secret storage (/etc/, /var/lib/, /home/, /root/, /run/secrets/); credentials must live exclusively in ephemeral tmpfs/ramfs under /run/",
    }
  else if !(_is_clean_abs_path dir) || !(std.string.is_match "^/run/[A-Za-z0-9._/-]+$" dir) then
    'Error {
      message = "HardwareAttestedCredential violation: credential_dir '%{dir}' must be a clean normalized subdirectory strictly under /run/",
    }
  else
    'Ok
in

let _is_ephemeral_run_dir = fun dir =>
  _validate_ephemeral_run_dir dir == 'Ok
in

let _is_valid_ucan_ttl_secs = fun v =>
  std.is_number v
  && std.number.is_integer v
  && v >= 1
  && v <= _max_ucan_ttl_secs
in

let _validate_hardware_attested_credential = fun v =>
  if !(std.is_record v) then
    'Error {
      message = "HardwareAttestedCredential violation: expected record { hw_root_kind, credential_dir, max_ucan_ttl_secs, require_ephemeral_ramfs }",
    }
  else if !(std.record.has_field "hw_root_kind" v) || !(_is_hw_root_kind v.hw_root_kind) then
    'Error {
      message = "HardwareAttestedCredential violation: hw_root_kind must be one of 'tpm2 | 'apple_m1n1 | 'software_fallback_audit",
    }
  else if !(std.record.has_field "credential_dir" v) then
    'Error {
      message = "HardwareAttestedCredential violation: missing required credential_dir under /run/",
    }
  else
    _validate_ephemeral_run_dir v.credential_dir
    |> match {
      'Error e => 'Error e,
      'Ok =>
        if !(std.record.has_field "max_ucan_ttl_secs" v) || !(_is_valid_ucan_ttl_secs v.max_ucan_ttl_secs) then
          'Error {
            message = "HardwareAttestedCredential violation: max_ucan_ttl_secs must be an integer in 1..=%{std.to_string _max_ucan_ttl_secs} (ephemeral UCAN ceiling <= 300s)",
          }
        else if !(std.record.has_field "require_ephemeral_ramfs" v)
        || !(std.is_bool v.require_ephemeral_ramfs)
        || v.require_ephemeral_ramfs != true then
          'Error {
            message = "HardwareAttestedCredential violation: require_ephemeral_ramfs must equal true",
          }
        else
          'Ok,
    }
in

let _is_hardware_attested_credential = fun v =>
  _validate_hardware_attested_credential v == 'Ok
in

let _HardwareAttestedCredential =
  std.contract.custom (fun label value =>
    _validate_hardware_attested_credential value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _EphemeralRunDir =
  std.contract.custom (fun label value =>
    _validate_ephemeral_run_dir value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _UcanTtlSecs300 =
  std.contract.custom (fun label value =>
    if _is_valid_ucan_ttl_secs value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "UcanTtlSecs300 violation: expected integer in 1..=%{std.to_string _max_ucan_ttl_secs}"
      |> std.contract.blame
  )
in

let _assert_error_contains = fun res needle =>
  res
  |> match {
    'Ok => false,
    'Error e => std.string.contains needle e.message,
  }
in

# ---------------------------------------------------------------------------
# Self-contained contract tests (positive PASS + negative REJECT proofs)
# ---------------------------------------------------------------------------

let _valid_blake3 = "0d66d411a21e80d93afa1487b002a1867432c04ba1d08dc790d259639f6a69c4" in

let _valid_sandbox_systemd =
  _derive_systemd_sandbox {
    read_write_paths = ["/run/mantle-wasi"],
    read_only_paths = ["/etc/mantle-wasi"],
  }
in

let _valid_sandbox_nixos =
  _derive_nixos_sandbox {
    read_write_paths = ["/run/mantle-hw-attest"],
  }
in

let _valid_wasi_policy =
  {
    allowed_preopens = ["/run/mantle-wasi/sandbox", "/var/lib/mantle-wasi/work::/work"],
    allow_network = false,
    inherit_host_env = false,
    allowed_env_keys = ["WASI_PROBE_MODE"],
    max_fuel = 10000000,
    max_memory_mib = 128,
    wasm_blake3 = _valid_blake3,
  } | _WasiComponentPolicy
in

let _valid_hw_cred_tpm2 =
  {
    hw_root_kind = 'tpm2,
    credential_dir = "/run/mantle-hw-attest",
    max_ucan_ttl_secs = 300,
    require_ephemeral_ramfs = true,
  } | _HardwareAttestedCredential
in

let _valid_hw_cred_apple =
  {
    hw_root_kind = 'apple_m1n1,
    credential_dir = "/run/mantle-hw-attest/apple",
    max_ucan_ttl_secs = 120,
    require_ephemeral_ramfs = true,
  } | _HardwareAttestedCredential
in

let _valid_hw_cred_fallback =
  {
    hw_root_kind = 'software_fallback_audit,
    credential_dir = "/run/mantle-hw-attest/audit",
    max_ucan_ttl_secs = 60,
    require_ephemeral_ramfs = true,
  } | _HardwareAttestedCredential
in

let _base_sandbox = {
  ProtectSystem | default = "strict",
  ProtectHome | default = true,
  NoNewPrivileges | default = true,
  PrivateTmp | default = true,
  LockPersonality | default = true,
  RestrictSUIDSGID | default = true,
  SystemCallArchitectures | default = "native",
  SystemCallFilter | default = _default_syscall_filter,
  ReadWritePaths | default = ["/run/mantle-hw-attest"],
}
in

let _base_wasi_policy = {
  allowed_preopens | default = ["/run/mantle-wasi/sandbox", "/var/lib/mantle-wasi/work::/work"],
  allow_network | default = false,
  inherit_host_env | default = false,
  allowed_env_keys | default = ["WASI_PROBE_MODE"],
  max_fuel | default = 10000000,
  max_memory_mib | default = 128,
  wasm_blake3 | default = _valid_blake3,
}
in

let _base_hw_cred = {
  hw_root_kind | default = 'tpm2,
  credential_dir | default = "/run/mantle-hw-attest",
  max_ucan_ttl_secs | default = 300,
  require_ephemeral_ramfs | default = true,
}
in

let _tests =
  [
    # Positive ContractDerivedSandbox checks
    _is_contract_derived_sandbox _valid_sandbox_systemd,
    _is_contract_derived_sandbox _valid_sandbox_nixos,
    _is_contract_derived_sandbox { sections = { Service = _valid_sandbox_systemd } },
    _assert_contract_derived_sandbox _valid_sandbox_systemd,
    _valid_sandbox_systemd.ProtectSystem == "strict",
    _valid_sandbox_systemd.ProtectHome == "true",
    _valid_sandbox_systemd.NoNewPrivileges == "true",
    _valid_sandbox_systemd.PrivateTmp == "true",
    _valid_sandbox_systemd.LockPersonality == "true",
    _valid_sandbox_systemd.RestrictSUIDSGID == "true",
    _valid_sandbox_nixos.ProtectHome == true,
    _valid_sandbox_nixos.NoNewPrivileges == true,
    _is_contract_derived_sandbox (_derive_systemd_sandbox { read_write_paths = [] }),

    # Negative ContractDerivedSandbox rejections
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ProtectSystem = "full" }))
      "ProtectSystem",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ProtectHome = false }))
      "ProtectHome",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { NoNewPrivileges = false }))
      "NoNewPrivileges",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { PrivateTmp = false }))
      "PrivateTmp",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { LockPersonality = false }))
      "LockPersonality",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { RestrictSUIDSGID = false }))
      "RestrictSUIDSGID",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { SystemCallFilter = [] }))
      "SystemCallFilter",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ReadWritePaths = ["/"] }))
      "root wildcard '/'",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ReadWritePaths = ["/etc"] }))
      "/etc",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ReadWritePaths = ["/etc/mantle"] }))
      "/etc",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ReadWritePaths = ["/boot"] }))
      "/boot",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ReadWritePaths = ["/nix/store"] }))
      "/nix/store",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ReadWritePaths = ["/mantle/store"] }))
      "/mantle/store",
    _assert_error_contains
      (_validate_contract_derived_sandbox (_base_sandbox & { ReadWritePaths = ["/run/mantle/../etc"] }))
      "traversal",

    # Positive WasiComponentPolicy checks
    _is_wasi_component_policy _valid_wasi_policy,
    _is_wasi_component_policy {
      allowed_preopens = [],
      allow_network = false,
      max_fuel = 1000,
      max_memory_mib = 512,
      wasm_blake3 = _valid_blake3,
    },

    # Negative WasiComponentPolicy rejections
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { allowed_preopens = ["/"] }))
      "root wildcard '/'",
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { allowed_preopens = ["/var/*"] }))
      "wildcard",
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { allowed_preopens = ["/etc"] }))
      "forbidden host root",
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { allowed_preopens = ["/run/mantle-wasi/../etc"] }))
      "traversal",
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { inherit_host_env = true }))
      "ambient host-env inheritance",
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { allowed_env_keys = ["LD_PRELOAD"] }))
      "allowed_env_keys",
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { max_memory_mib = 513 }))
      "max_memory_mib",
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { max_fuel = 0 }))
      "max_fuel",
    _assert_error_contains
      (_validate_wasi_component_policy (_base_wasi_policy & { wasm_blake3 = "deadbeef" }))
      "wasm_blake3",

    # Positive HardwareAttestedCredential checks
    _is_hardware_attested_credential _valid_hw_cred_tpm2,
    _is_hardware_attested_credential _valid_hw_cred_apple,
    _is_hardware_attested_credential _valid_hw_cred_fallback,

    # Negative HardwareAttestedCredential rejections
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { credential_dir = "/etc/mantle-ucan" }))
      "static/persistent secret storage",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { credential_dir = "/var/lib/mantle-ucan" }))
      "static/persistent secret storage",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { credential_dir = "/home/brittonr/secrets" }))
      "static/persistent secret storage",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { credential_dir = "/root/secrets" }))
      "static/persistent secret storage",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { credential_dir = "/run/secrets/ucan" }))
      "static/persistent secret storage",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { credential_dir = "/run/../etc/ucan" }))
      "traversal",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { max_ucan_ttl_secs = 301 }))
      "300",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { max_ucan_ttl_secs = 0 }))
      "300",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { require_ephemeral_ramfs = false }))
      "require_ephemeral_ramfs",
    _assert_error_contains
      (_validate_hardware_attested_credential (_base_hw_cred & { hw_root_kind = 'invalid_hw }))
      "hw_root_kind",
  ]
  |> std.test.assert_all
in

{
  # Constants
  max_wasi_memory_mib = _max_wasi_memory_mib,
  max_wasi_fuel = _max_wasi_fuel,
  max_ucan_ttl_secs = _max_ucan_ttl_secs,
  forbidden_rw_roots = _forbidden_rw_roots,
  forbidden_wasi_preopen_roots = _forbidden_wasi_preopen_roots,
  forbidden_static_secret_roots = _forbidden_static_secret_roots,
  default_syscall_filter = _default_syscall_filter,

  # Predicates & validators
  has_path_traversal = _has_path_traversal,
  is_clean_abs_path = _is_clean_abs_path,
  is_blake3_hex64 = _is_blake3_hex64,
  is_safe_rw_path = _is_safe_rw_path,
  validate_rw_path = _validate_rw_path,
  validate_rw_paths = _validate_rw_paths,
  validate_syscall_filter = _validate_syscall_filter,
  is_contract_derived_sandbox = _is_contract_derived_sandbox,
  validate_contract_derived_sandbox = _validate_contract_derived_sandbox,
  assert_contract_derived_sandbox = _assert_contract_derived_sandbox,
  is_safe_wasi_preopen = _is_safe_wasi_preopen,
  validate_wasi_preopen = _validate_wasi_preopen,
  is_wasi_component_policy = _is_wasi_component_policy,
  validate_wasi_component_policy = _validate_wasi_component_policy,
  is_hw_root_kind = _is_hw_root_kind,
  is_ephemeral_run_dir = _is_ephemeral_run_dir,
  validate_ephemeral_run_dir = _validate_ephemeral_run_dir,
  is_valid_ucan_ttl_secs = _is_valid_ucan_ttl_secs,
  is_hardware_attested_credential = _is_hardware_attested_credential,
  validate_hardware_attested_credential = _validate_hardware_attested_credential,

  # Sandbox directive generators
  derive_systemd_sandbox = _derive_systemd_sandbox,
  derive_nixos_sandbox = _derive_nixos_sandbox,

  # Compile-time Nickel contracts
  ContractDerivedSandbox = _ContractDerivedSandbox,
  WasiComponentPolicy = _WasiComponentPolicy,
  Blake3Hex64 = _Blake3Hex64,
  HwRootKind = _HwRootKind,
  EphemeralRunDir = _EphemeralRunDir,
  UcanTtlSecs300 = _UcanTtlSecs300,
  HardwareAttestedCredential = _HardwareAttestedCredential,

  # Self-contained contract tests
  tests = _tests,
}
