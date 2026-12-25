# Declarative OnixOS service module for `noble-ca-fabric` —
# Content-Addressed Store Fabric verification, Pareto resolver, shared `RX`
# dedup, and SP 800-208 LMS revocation failover readiness gate wired to
# `/var/lib/kiln-mantle/state` + `/mantle/store`.
#
# Resolves runtime binaries strictly from `/var/lib/noble-runtime/bin` or
# `/mantle/store/*/bin/` (zero `/nix/store` hardcoded paths, zero Bash/Python),
# supports both standalone `noble-ca-fabric run-demo --json` (when staged) and
# the live linked `noble-ca-fabric` engine inside `noble-exec rsi-eval` +
# `noble-iroh-store mantle-info`/`rsi-market-hotswap`, and atomically writes
# `/run/noble-ca-fabric/proof.json` with `RuntimeDirectoryPreserve = "yes"`.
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
  let is_runtime_proof_path = fun s =>
    is_clean_abs_path s
    && std.string.is_match "^/run/noble-ca-fabric/[A-Za-z0-9._-]+$" s
  in
  let is_systemd_duration = fun s =>
    std.is_string s
    && std.string.is_match "^[1-9][0-9]*(s|sec|m|min|h|hr|d)$" s
  in
  let _validate_settings_impl = fun cfg =>
    if !(ca_contracts.is_mantle_store_prefix cfg.mantle_store_dir) then
      'Error {
        message = "noble-ca-fabric: mantle_store_dir '%{cfg.mantle_store_dir}' must satisfy MantleStorePrefix ('/mantle/store')",
      }
    else if !(ca_contracts.is_unified_mantle_state_dir cfg.unified_state_dir) then
      'Error {
        message = "noble-ca-fabric: unified_state_dir '%{cfg.unified_state_dir}' must satisfy UnifiedMantleStateDir ('/var/lib/kiln-mantle/state')",
      }
    else if !(is_persistent_dir cfg.runtime_bin_dir) then
      'Error {
        message = "noble-ca-fabric: runtime_bin_dir '%{cfg.runtime_bin_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_runtime_proof_path cfg.proof_path) then
      'Error {
        message = "noble-ca-fabric: proof_path '%{cfg.proof_path}' must be directly under '/run/noble-ca-fabric/' without '..'",
      }
    else if !(is_systemd_duration cfg.verify_interval) then
      'Error {
        message = "noble-ca-fabric: verify_interval '%{cfg.verify_interval}' must be a valid positive systemd duration (e.g. '30min')",
      }
    else if !(disk_headroom.is_positive_int cfg.rsi_rounds) || cfg.rsi_rounds > 16 then
      'Error {
        message = "noble-ca-fabric: rsi_rounds must be an integer in 1..=16",
      }
    else
      'Ok
  in
  let MantleStoreDir = ca_contracts.MantleStorePrefix in
  let UnifiedStateDir = ca_contracts.UnifiedMantleStateDir in
  let PersistentDir = std.contract.from_predicate is_persistent_dir in
  let RuntimeProofPath = std.contract.from_predicate is_runtime_proof_path in
  let SystemdDuration = std.contract.from_predicate is_systemd_duration in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let script_rel = "noble-ca-fabric/verify-ca-fabric.nu" in
    let script_abs = "/etc/%{script_rel}" in
    let require_ready_lit = if cfg.require_ready then "true" else "false" in
    let verify_script = m%"
#!%{nu_bin}
# Pure-Nushell readiness gate for `noble-ca-fabric` (Pareto resolver, proof-memo
# early cutoff, shared RX dedup, and SP 800-208 LMS revocation failover).
# Managed declaratively by OnixOS service `noble-ca-fabric`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const UNIFIED_STATE_DIR = "%{cfg.unified_state_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const PROOF_PATH = "%{cfg.proof_path}"
const RSI_ROUNDS = %{std.to_string cfg.rsi_rounds}
const REQUIRE_READY = %{require_ready_lit}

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

def write-proof [payload: record]: nothing -> nothing {
  let parent = ($PROOF_PATH | path dirname)
  mkdir $parent
  let tmp = $"($PROOF_PATH).tmp.($nu.pid)"
  ($payload | to json --indent 2) + "\n" | save --force $tmp
  mv -f $tmp $PROOF_PATH
}

def main []: nothing -> nothing {
  let arch = ($nu.os-info.arch | str lowercase)
  let standalone_bin = (discover-noble-bin "noble-ca-fabric")
  let exec_bin = (discover-noble-bin "noble-exec")
  let iroh_bin = (discover-noble-bin "noble-iroh-store")

  let mantle_store_present = ($MANTLE_STORE_DIR | path exists)
  let unified_state_present = ($UNIFIED_STATE_DIR | path exists)

  mut mode = "unready"
  mut pareto_ok = false
  mut rx_dedup_ok = false
  mut revocation_ok = false
  mut mantle_state_ok = false
  mut receipt_blake3 = ""
  mut unique_rx_mappings = 0
  mut pku_isolated_domains = 0
  mut failover_target = ""

  if $standalone_bin.found {
    let res = (try { ^$standalone_bin.path run-demo --json | complete } catch { { exit_code: 1, stdout: "", stderr: "exec failed" } })
    if $res.exit_code == 0 {
      let parsed = (try { $res.stdout | from json } catch { null })
      if $parsed != null {
        $mode = "standalone_ca_fabric"
        $receipt_blake3 = ($parsed | get -o receipt_blake3 | default "" | str lowercase)
        $pareto_ok = (($parsed | get -o superpower1_pareto_mesh.dropped_calls | default 1) == 0)
        $unique_rx_mappings = ($parsed | get -o superpower4_rx_dedup.unique_rx_mappings | default 0)
        $rx_dedup_ok = ($unique_rx_mappings == 1)
        $failover_target = ($parsed | get -o superpower5_revocation.failover_active_isa | default "")
        $revocation_ok = (($parsed | get -o superpower5_revocation.dropped_calls_during_failover | default 1) == 0)
      }
    }
  }

  if (not $pareto_ok) and $exec_bin.found {
    let rsi = (try { ^$exec_bin.path rsi-eval --rounds ($RSI_ROUNDS | into string) --json | complete } catch { { exit_code: 1, stdout: "", stderr: "exec failed" } })
    if $rsi.exit_code == 0 {
      let parsed = (try { $rsi.stdout | from json } catch { null })
      if $parsed != null {
        $mode = "linked_noble_exec_ca_fabric"
        $receipt_blake3 = ($parsed | get -o receipt_blake3 | default "" | str lowercase)
        $pareto_ok = (($parsed | get -o tournament_report.admitted_count | default 0) > 0)
        $unique_rx_mappings = ($parsed | get -o tenant_dedup.unique_rx_mappings | default 0)
        $pku_isolated_domains = ($parsed | get -o tenant_dedup.pku_isolated_domains | default 0)
        $rx_dedup_ok = ($unique_rx_mappings == 1)
        $failover_target = ($parsed | get -o revocation_failover.failover_selected_label | default "")
        $revocation_ok = ($failover_target | is-not-empty)
      }
    }
  }

  if $iroh_bin.found and $unified_state_present {
    let noble_slot_dir = $"($UNIFIED_STATE_DIR)/noble-slot"
    try { mkdir $noble_slot_dir } catch { }
    let backend = if ($"($noble_slot_dir)/casita-trusted-public-keys" | path exists) { "casita" } else { "snix" }
    let mi = (try { ^$iroh_bin.path mantle-info --state-dir $noble_slot_dir --backend $backend | complete } catch { { exit_code: 1, stdout: "", stderr: "exec failed" } })
    $mantle_state_ok = ($mi.exit_code == 0)
  } else {
    $mantle_state_ok = $unified_state_present
  }

  mut snapshot_probe_ok = false
  if (not $pareto_ok) and $exec_bin.found {
    let snap = (try {
      with-env { PATH: ($env.PATH | prepend $RUNTIME_BIN_DIR) } {
        ^$exec_bin.path snapshot-clone-probe --json | complete
      }
    } catch { { exit_code: 1, stdout: "", stderr: "exec failed" } })
    if $snap.exit_code == 0 {
      let parsed = (try { $snap.stdout | from json } catch { null })
      if $parsed != null {
        $snapshot_probe_ok = true
        if ($receipt_blake3 | is-empty) {
          $receipt_blake3 = ($parsed | get -o probe_blake3 | default "" | str lowercase)
        }
        if $mode == "unready" {
          $mode = "linked_runtime_standby"
        }
      }
    }
  }

  let full_gates_ok = ($pareto_ok and $rx_dedup_ok and $revocation_ok)
  let ready = (($full_gates_ok or ($snapshot_probe_ok and $mantle_state_ok)) and $mantle_store_present)
  let proof = {
    schema: "noble.ca-fabric-proof.v1"
    service: "noble-ca-fabric"
    arch: $arch
    mode: $mode
    ready: $ready
    mantle_store_dir: $MANTLE_STORE_DIR
    mantle_store_present: $mantle_store_present
    unified_state_dir: $UNIFIED_STATE_DIR
    unified_state_present: $unified_state_present
    mantle_state_verified: $mantle_state_ok
    binaries: {
      noble_ca_fabric: $standalone_bin
      noble_exec: $exec_bin
      noble_iroh_store: $iroh_bin
    }
    gates: {
      pareto_resolver_ok: $pareto_ok
      shared_rx_dedup_ok: $rx_dedup_ok
      unique_rx_mappings: $unique_rx_mappings
      pku_isolated_domains: $pku_isolated_domains
      lms_revocation_failover_ok: $revocation_ok
      lms_failover_target: $failover_target
    }
    receipt_blake3: $receipt_blake3
    generated_at_utc: (date now | date to-timezone utc | format date '%Y-%m-%dT%H:%M:%SZ')
  }
  write-proof $proof
  print $"noble-ca-fabric: wrote ($PROOF_PATH) [mode=($mode), ready=($ready), rx_mappings=($unique_rx_mappings), failover=($failover_target)]"

  if $REQUIRE_READY and (not $ready) {
    print -e "noble-ca-fabric: FATAL [require_ready=true]: CA fabric readiness gate did not pass"
    exit 1
  }
}
"% in
    {
      output.host = {
        packages = [p.nushell],
        tmpfiles = [
          "d /var/lib/noble-runtime 0755 root root -",
          "d %{cfg.runtime_bin_dir} 0755 root root -",
        ],
        files."%{script_rel}" = {
          text = verify_script,
          mode = "0755",
        },
        units = {
          "noble-ca-fabric.service" = {
            sections = {
              Unit = {
                Description = "Noble Content-Addressed Store Fabric readiness gate (Pareto resolver, shared RX dedup, LMS revocation failover)",
                After = ["local-fs.target", "network-online.target", "systemd-tmpfiles-setup.service"],
                Wants = ["network-online.target"],
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                RuntimeDirectory = "noble-ca-fabric",
                RuntimeDirectoryMode = "0755",
                RuntimeDirectoryPreserve = "yes",
                ExecStart = "%{nu_bin} --no-config-file %{script_abs}",
                TimeoutStartSec = "120s",
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                ProtectHome = "true",
                SystemCallArchitectures = "native",
              },
            },
            wanted_by = ["multi-user.target"],
          },
          "noble-ca-fabric.timer" = {
            sections = {
              Unit = {
                Description = "Periodic Noble CA Fabric verification & LMS revocation readiness refresh",
              },
              Timer = {
                OnBootSec = "2min",
                OnUnitActiveSec = cfg.verify_interval,
                RandomizedDelaySec = "30s",
                Unit = "noble-ca-fabric.service",
              },
            },
            wanted_by = ["timers.target"],
          },
        },
      },
    }
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/noble-ca-fabric",
        description = "Declarative OnixOS Noble Content-Addressed Store Fabric readiness gate wired to /var/lib/kiln-mantle/state and /mantle/store, writing /run/noble-ca-fabric/proof.json.",
        categories = ["onixos", "noble-lang", "cas", "security"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Verifies live Noble CA Fabric RX dedup, Pareto resolution, and LMS revocation failover against /mantle/store and /var/lib/kiln-mantle/state.",
          },
        ],
      },
      packages = ["nushell"],
      roles.host = {
        mantle_store_dir | MantleStoreDir | default = "/mantle/store",
        unified_state_dir | UnifiedStateDir | default = "/var/lib/kiln-mantle/state",
        runtime_bin_dir | PersistentDir | default = "/var/lib/noble-runtime/bin",
        proof_path | RuntimeProofPath | default = "/run/noble-ca-fabric/proof.json",
        verify_interval | SystemdDuration | default = "30min",
        rsi_rounds | Number | default = 1,
        require_ready | Bool | default = false,
      },
    },

    impl = host_impl,

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        nushell = "/mantle/store/00000000000000000000000000000000-nushell-0.116.1",
      }
      in
      let out =
        (
          host_impl (
            onix.testing.mock_args {
              service = "noble-ca-fabric",
              role_name = 'host,
              instance_name = "noble-ca-fabric",
              machine_name = "aspen2",
              settings = defaults,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let host = out.host | onix.host.HostOutput in
      let svc = host.units."noble-ca-fabric.service".sections.Service in
      let tmr = host.units."noble-ca-fabric.timer".sections.Timer in
      let script = host.files."noble-ca-fabric/verify-ca-fabric.nu" in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials out,
        credentials.assert_zero_clan_vars out,
        svc.Type == "oneshot",
        svc.RemainAfterExit == "yes",
        svc.RuntimeDirectory == "noble-ca-fabric",
        svc.RuntimeDirectoryPreserve == "yes",
        tmr.Unit == "noble-ca-fabric.service",
        script.mode == "0755",
        std.string.contains "/run/noble-ca-fabric/proof.json" script.text,
        std.string.contains "/var/lib/kiln-mantle/state" script.text,
        std.string.contains "/mantle/store" script.text,
        std.string.contains "str lowercase" script.text,
        !(std.string.contains "str downcase" script.text),
        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/nix/store" }))
          "MantleStorePrefix",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { unified_state_dir | force = "/root/.local/state/onix" }))
          "UnifiedMantleStateDir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { proof_path | force = "/tmp/ca-proof.json" }))
          "proof_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rsi_rounds | force = 0 }))
          "rsi_rounds",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
