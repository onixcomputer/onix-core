# Declarative OnixOS service module for `noble-ouroboros` —
# Self-Hosted Ouroboros Store DAG bootstrap & continuous fail-closed verifier
# (`noble ouroboros bootstrap` + `noble ouroboros verify`) into
# `/var/lib/noble-ouroboros/store`.
#
# Asserts 4-way fixed-point parity (`four_way_parity == true`),
# `genesis_anchored == true`, `self_admitted == true`, and
# `parent_reproofs_required == 0`, writing `/run/noble-ouroboros/proof.json`
# with `RuntimeDirectoryPreserve = "yes"`.
#
# Resolves `noble` strictly from `/var/lib/noble-runtime/bin` or
# `/mantle/store/*/bin/` (zero `/nix/store` hardcoded paths, zero Bash/Python).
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
    && std.string.is_match "^/run/noble-ouroboros/[A-Za-z0-9._-]+$" s
  in
  let is_systemd_duration = fun s =>
    std.is_string s
    && std.string.is_match "^[1-9][0-9]*(s|sec|m|min|h|hr|d)$" s
  in
  let _validate_settings_impl = fun cfg =>
    if !(ca_contracts.is_mantle_store_prefix cfg.mantle_store_dir) then
      'Error {
        message = "noble-ouroboros: mantle_store_dir '%{cfg.mantle_store_dir}' must satisfy MantleStorePrefix ('/mantle/store')",
      }
    else if !(is_persistent_dir cfg.runtime_bin_dir) then
      'Error {
        message = "noble-ouroboros: runtime_bin_dir '%{cfg.runtime_bin_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_persistent_dir cfg.store_dir) then
      'Error {
        message = "noble-ouroboros: store_dir '%{cfg.store_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_runtime_proof_path cfg.proof_path) then
      'Error {
        message = "noble-ouroboros: proof_path '%{cfg.proof_path}' must be directly under '/run/noble-ouroboros/' without '..'",
      }
    else if !(is_systemd_duration cfg.verify_interval) then
      'Error {
        message = "noble-ouroboros: verify_interval '%{cfg.verify_interval}' must be a valid positive systemd duration (e.g. '30min')",
      }
    else
      'Ok
  in
  let MantleStoreDir = ca_contracts.MantleStorePrefix in
  let PersistentDir = std.contract.from_predicate is_persistent_dir in
  let RuntimeProofPath = std.contract.from_predicate is_runtime_proof_path in
  let SystemdDuration = std.contract.from_predicate is_systemd_duration in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let script_rel = "noble-ouroboros/converge-ouroboros.nu" in
    let script_abs = "/etc/%{script_rel}" in
    let require_ready_lit = if cfg.require_ready then "true" else "false" in
    let converge_script = m%"
#!%{nu_bin}
# Pure-Nushell Self-Hosted Ouroboros Store DAG bootstrap & continuous verifier.
# Managed declaratively by OnixOS service `noble-ouroboros`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const STORE_DIR = "%{cfg.store_dir}"
const PROOF_PATH = "%{cfg.proof_path}"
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

def main [
  --force-bootstrap # Re-run `noble ouroboros bootstrap` even if manifest exists
]: nothing -> nothing {
  let arch = ($nu.os-info.arch | str lowercase)
  let noble_bin = (discover-noble-bin "noble")
  mkdir $STORE_DIR

  let manifest_path = $"($STORE_DIR)/ouroboros-manifest.json"
  let receipt_path = $"($STORE_DIR)/ouroboros-receipt.json"

  mut bootstrap_ok = false
  mut verify_ok = false
  mut tcb_node_count = 0
  mut four_way_parity = false
  mut genesis_anchored = false
  mut self_admitted = false
  mut parent_reproofs_required = -1
  mut dag_root_blake3 = ""
  mut receipt_blake3 = ""
  mut error_detail = ""

  if $noble_bin.found {
    if $force_bootstrap or (not ($manifest_path | path exists)) {
      let parent_dir = ($STORE_DIR | path dirname)
      let has_kernels = ($"($parent_dir)/kernels" | path exists)
      let boot = (try {
        if $has_kernels {
          ^$noble_bin.path ouroboros bootstrap --store-dir $STORE_DIR --repo-root $parent_dir --json | complete
        } else {
          ^$noble_bin.path ouroboros bootstrap --store-dir $STORE_DIR --json | complete
        }
      } catch { { exit_code: 1, stdout: "", stderr: "bootstrap exec failed" } })
      if $boot.exit_code == 0 {
        $bootstrap_ok = true
      } else {
        $error_detail = ($boot.stderr | str trim)
      }
    } else {
      $bootstrap_ok = true
    }

    if $bootstrap_ok {
      let ver = (try { ^$noble_bin.path ouroboros verify --store-dir $STORE_DIR --json | complete } catch { { exit_code: 1, stdout: "", stderr: "verify exec failed" } })
      if $ver.exit_code == 0 {
        let parsed = (try { $ver.stdout | from json } catch { null })
        if $parsed != null {
          $verify_ok = true
          $tcb_node_count = ($parsed | get -o node_count | default ($parsed | get -o tcb_node_count | default 0))
          $four_way_parity = ($parsed | get -o four_way_parity | default false)
          $genesis_anchored = ($parsed | get -o genesis_anchored | default false)
          $self_admitted = ($parsed | get -o self_admitted | default false)
          $parent_reproofs_required = ($parsed | get -o parent_reproofs_required | default (-1))
          $dag_root_blake3 = ($parsed | get -o root_merkle_blake3 | default "" | str lowercase)
          $receipt_blake3 = ($parsed | get -o receipt_blake3 | default "" | str lowercase)
        } else {
          $error_detail = "failed parsing noble ouroboros verify JSON output"
        }
      } else {
        $error_detail = ($ver.stderr | str trim)
      }
    }
  } else {
    $error_detail = $"noble binary not found under ($RUNTIME_BIN_DIR) or ($MANTLE_STORE_DIR)"
  }

  let fixed_point_ok = (
    $verify_ok
    and $four_way_parity
    and $genesis_anchored
    and $self_admitted
    and ($parent_reproofs_required == 0)
  )

  let proof = {
    schema: "noble.ouroboros-proof.v1"
    service: "noble-ouroboros"
    arch: $arch
    ready: $fixed_point_ok
    mantle_store_dir: $MANTLE_STORE_DIR
    store_dir: $STORE_DIR
    manifest_path: $manifest_path
    receipt_path: $receipt_path
    binary: $noble_bin
    bootstrap_ok: $bootstrap_ok
    verify_ok: $verify_ok
    tcb_node_count: $tcb_node_count
    four_way_parity: $four_way_parity
    genesis_anchored: $genesis_anchored
    self_admitted: $self_admitted
    parent_reproofs_required: $parent_reproofs_required
    dag_root_blake3: $dag_root_blake3
    receipt_blake3: $receipt_blake3
    error_detail: $error_detail
    generated_at_utc: (date now | date to-timezone utc | format date '%Y-%m-%dT%H:%M:%SZ')
  }
  write-proof $proof
  print $"noble-ouroboros: wrote ($PROOF_PATH) [arch=($arch), ready=($fixed_point_ok), nodes=($tcb_node_count), four_way_parity=($four_way_parity), parent_reproofs_required=($parent_reproofs_required)]"

  if $REQUIRE_READY and (not $fixed_point_ok) {
    print -e $"noble-ouroboros: FATAL [require_ready=true]: Ouroboros DAG fixed-point verification failed: ($error_detail)"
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
          "d /var/lib/noble-ouroboros 0755 root root -",
          "d %{cfg.store_dir} 0755 root root -",
        ],
        files."%{script_rel}" = {
          text = converge_script,
          mode = "0755",
        },
        units = {
          "noble-ouroboros.service" = {
            sections = {
              Unit = {
                Description = "Noble Self-Hosted Ouroboros Store DAG bootstrap & 4-way fixed-point verifier",
                After = ["local-fs.target", "systemd-tmpfiles-setup.service"],
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                RuntimeDirectory = "noble-ouroboros",
                RuntimeDirectoryMode = "0755",
                RuntimeDirectoryPreserve = "yes",
                StateDirectory = "noble-ouroboros",
                StateDirectoryMode = "0755",
                ExecStart = "%{nu_bin} --no-config-file %{script_abs}",
                ExecReload = "%{nu_bin} --no-config-file %{script_abs} --force-bootstrap",
                TimeoutStartSec = "120s",
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                ProtectHome = "true",
                SystemCallArchitectures = "native",
              },
            },
            wanted_by = ["multi-user.target"],
          },
          "noble-ouroboros.timer" = {
            sections = {
              Unit = {
                Description = "Periodic Noble Self-Hosted Ouroboros Store DAG fail-closed verification",
              },
              Timer = {
                OnBootSec = "90s",
                OnUnitActiveSec = cfg.verify_interval,
                RandomizedDelaySec = "30s",
                Unit = "noble-ouroboros.service",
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
        name = "onix-core/noble-ouroboros",
        description = "Declarative OnixOS Self-Hosted Ouroboros Store DAG bootstrap and continuous 4-way fixed-point verifier writing /run/noble-ouroboros/proof.json.",
        categories = ["onixos", "noble-lang", "cas", "verification"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Bootstraps and continuously audits the Noble Ouroboros .npkg v3 CAS Store DAG via systemd service and timer.",
          },
        ],
      },
      packages = ["nushell"],
      roles.host = {
        mantle_store_dir | MantleStoreDir | default = "/mantle/store",
        runtime_bin_dir | PersistentDir | default = "/var/lib/noble-runtime/bin",
        store_dir | PersistentDir | default = "/var/lib/noble-ouroboros/store",
        proof_path | RuntimeProofPath | default = "/run/noble-ouroboros/proof.json",
        verify_interval | SystemdDuration | default = "30min",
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
              service = "noble-ouroboros",
              role_name = 'host,
              instance_name = "noble-ouroboros",
              machine_name = "aspen2",
              settings = defaults,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let host = out.host | onix.host.HostOutput in
      let svc = host.units."noble-ouroboros.service".sections.Service in
      let tmr = host.units."noble-ouroboros.timer".sections.Timer in
      let script = host.files."noble-ouroboros/converge-ouroboros.nu" in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials out,
        credentials.assert_zero_clan_vars out,
        svc.Type == "oneshot",
        svc.RemainAfterExit == "yes",
        svc.RuntimeDirectory == "noble-ouroboros",
        svc.RuntimeDirectoryPreserve == "yes",
        tmr.Unit == "noble-ouroboros.service",
        script.mode == "0755",
        std.string.contains "/var/lib/noble-ouroboros/store" script.text,
        std.string.contains "/run/noble-ouroboros/proof.json" script.text,
        std.string.contains "four_way_parity" script.text,
        std.string.contains "parent_reproofs_required" script.text,
        std.string.contains "str lowercase" script.text,
        !(std.string.contains "str downcase" script.text),
        std.string.contains "/mantle/store" script.text,
        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/nix/store" }))
          "MantleStorePrefix",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { store_dir | force = "/tmp/ouroboros" }))
          "store_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { proof_path | force = "/tmp/proof.json" }))
          "proof_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { verify_interval | force = "0s" }))
          "verify_interval",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
