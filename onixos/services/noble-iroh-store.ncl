# Declarative OnixOS service module for `noble-iroh-store` —
# Zero-trust distributed Noble World Store telemetry & Iroh QUIC teleport
# readiness endpoint, writing `/run/noble-iroh-store/proof.json` with
# `RuntimeDirectoryPreserve = "yes"`.
#
# Resolves `noble-iroh-store` strictly from `/var/lib/noble-runtime/bin` or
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
  let is_runtime_path = fun s =>
    is_clean_abs_path s
    && std.string.is_match "^/run/noble-iroh-store/[A-Za-z0-9._-]+$" s
  in
  let is_peer_exchange_policy = fun s =>
    std.is_string s && (s == "full" || s == "direct")
  in
  let is_author_id = fun s =>
    std.is_string s
    && std.string.length s >= 1
    && std.string.length s <= 64
    && std.string.is_match "^[a-z0-9][a-z0-9._-]*$" s
  in
  let is_systemd_duration = fun s =>
    std.is_string s
    && std.string.is_match "^[1-9][0-9]*(s|sec|m|min|h|hr|d)$" s
  in
  let _validate_settings_impl = fun cfg =>
    if !(ca_contracts.is_mantle_store_prefix cfg.mantle_store_dir) then
      'Error {
        message = "noble-iroh-store: mantle_store_dir '%{cfg.mantle_store_dir}' must satisfy MantleStorePrefix ('/mantle/store')",
      }
    else if !(ca_contracts.is_unified_mantle_state_dir cfg.unified_state_dir) then
      'Error {
        message = "noble-iroh-store: unified_state_dir '%{cfg.unified_state_dir}' must satisfy UnifiedMantleStateDir ('/var/lib/kiln-mantle/state')",
      }
    else if !(is_persistent_dir cfg.runtime_bin_dir) then
      'Error {
        message = "noble-iroh-store: runtime_bin_dir '%{cfg.runtime_bin_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_persistent_dir cfg.data_dir) then
      'Error {
        message = "noble-iroh-store: data_dir '%{cfg.data_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_runtime_path cfg.proof_path) then
      'Error {
        message = "noble-iroh-store: proof_path '%{cfg.proof_path}' must be directly under '/run/noble-iroh-store/' without '..'",
      }
    else if !(is_runtime_path cfg.daemon_status_path) then
      'Error {
        message = "noble-iroh-store: daemon_status_path '%{cfg.daemon_status_path}' must be directly under '/run/noble-iroh-store/' without '..'",
      }
    else if cfg.proof_path == cfg.daemon_status_path then
      'Error {
        message = "noble-iroh-store: proof_path and daemon_status_path must be distinct",
      }
    else if !(is_clean_abs_path cfg.pubkey_json) then
      'Error {
        message = "noble-iroh-store: pubkey_json '%{cfg.pubkey_json}' must be a clean absolute path outside /nix/store and /run/secrets",
      }
    else if !(is_author_id cfg.author_id) then
      'Error {
        message = "noble-iroh-store: author_id '%{cfg.author_id}' must match ^[a-z0-9][a-z0-9._-]*$ (1..=64 chars)",
      }
    else if !(is_peer_exchange_policy cfg.peer_exchange) then
      'Error {
        message = "noble-iroh-store: peer_exchange '%{cfg.peer_exchange}' must be 'full' or 'direct'",
      }
    else if !(disk_headroom.is_positive_int cfg.gossip_interval_ms) || cfg.gossip_interval_ms > 60000 then
      'Error {
        message = "noble-iroh-store: gossip_interval_ms must be an integer in 1..=60000",
      }
    else if !(is_systemd_duration cfg.probe_interval) then
      'Error {
        message = "noble-iroh-store: probe_interval '%{cfg.probe_interval}' must be a valid positive systemd duration",
      }
    else
      'Ok
  in
  let MantleStoreDir = ca_contracts.MantleStorePrefix in
  let UnifiedStateDir = ca_contracts.UnifiedMantleStateDir in
  let PersistentDir = std.contract.from_predicate is_persistent_dir in
  let RuntimePath = std.contract.from_predicate is_runtime_path in
  let CleanAbsPath = std.contract.from_predicate is_clean_abs_path in
  let PeerExchangePolicy = std.contract.from_predicate is_peer_exchange_policy in
  let AuthorId = std.contract.from_predicate is_author_id in
  let SystemdDuration = std.contract.from_predicate is_systemd_duration in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let probe_rel = "noble-iroh-store/probe-iroh-store.nu" in
    let probe_abs = "/etc/%{probe_rel}" in
    let run_rel = "noble-iroh-store/run-iroh-store.nu" in
    let run_abs = "/etc/%{run_rel}" in
    let require_ready_lit = if cfg.require_ready then "true" else "false" in
    let probe_script = m%"
#!%{nu_bin}
# Pure-Nushell telemetry & World teleport readiness probe for `noble-iroh-store`.
# Managed declaratively by OnixOS service `noble-iroh-store`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const UNIFIED_STATE_DIR = "%{cfg.unified_state_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const DATA_DIR = "%{cfg.data_dir}"
const PROOF_PATH = "%{cfg.proof_path}"
const DAEMON_STATUS_PATH = "%{cfg.daemon_status_path}"
const PUBKEY_JSON = "%{cfg.pubkey_json}"
const AUTHOR_ID = "%{cfg.author_id}"
const PEER_EXCHANGE = "%{cfg.peer_exchange}"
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
  let bin = (discover-noble-bin "noble-iroh-store")
  mkdir $DATA_DIR

  mut mantle_info_ok = false
  mut hotswap_ok = false
  mut hotswap_receipt_blake3 = ""
  mut hotswap_rounds = 0

  if $bin.found {
    let noble_slot_dir = $"($UNIFIED_STATE_DIR)/noble-slot"
    try { mkdir $noble_slot_dir } catch { }
    let backend = if ($"($noble_slot_dir)/casita-trusted-public-keys" | path exists) { "casita" } else { "snix" }
    let mi = (try { ^$bin.path mantle-info --state-dir $noble_slot_dir --backend $backend | complete } catch { { exit_code: 1, stdout: "", stderr: "exec failed" } })
    $mantle_info_ok = ($mi.exit_code == 0)

    let hs = (try { ^$bin.path rsi-market-hotswap --json | complete } catch { { exit_code: 1, stdout: "", stderr: "exec failed" } })
    if $hs.exit_code == 0 {
      let parsed = (try { $hs.stdout | from json } catch { null })
      if $parsed != null {
        $hotswap_ok = true
        $hotswap_receipt_blake3 = ($parsed | get -o receipt_blake3 | default "" | str lowercase)
        $hotswap_rounds = ($parsed | get -o rounds | default [] | length)
      }
    }
  }

  let daemon_status = if ($DAEMON_STATUS_PATH | path exists) {
    try { open --raw $DAEMON_STATUS_PATH | from json } catch { null }
  } else {
    null
  }
  let daemon_live = ($daemon_status != null) and (($daemon_status | get -o status | default "") == "daemon_ready")
  let endpoint_id = if $daemon_live {
    $daemon_status | get -o endpoint_id | default "" | str lowercase
  } else {
    ""
  }

  let ready = ($bin.found and ($mantle_info_ok or $hotswap_ok))
  let proof = {
    schema: "noble.iroh-store-proof.v1"
    service: "noble-iroh-store"
    arch: $arch
    ready: $ready
    transport: "iroh-quic"
    author_id: $AUTHOR_ID
    peer_exchange: $PEER_EXCHANGE
    mantle_store_dir: $MANTLE_STORE_DIR
    unified_state_dir: $UNIFIED_STATE_DIR
    data_dir: $DATA_DIR
    pubkey_staged: ($PUBKEY_JSON | path exists)
    binary: $bin
    telemetry: {
      mantle_info_ok: $mantle_info_ok
      world_teleport_hotswap_ok: $hotswap_ok
      hotswap_rounds: $hotswap_rounds
      hotswap_receipt_blake3: $hotswap_receipt_blake3
      daemon_live: $daemon_live
      iroh_endpoint_id: $endpoint_id
    }
    generated_at_utc: (date now | date to-timezone utc | format date '%Y-%m-%dT%H:%M:%SZ')
  }
  write-proof $proof
  print $"noble-iroh-store: wrote ($PROOF_PATH) [arch=($arch), ready=($ready), hotswap_ok=($hotswap_ok), daemon_live=($daemon_live)]"

  if $REQUIRE_READY and (not $ready) {
    print -e "noble-iroh-store: FATAL [require_ready=true]: noble-iroh-store binary or World teleport readiness check failed"
    exit 1
  }
}
"% in
    let run_script = m%"
#!%{nu_bin}
# Pure-Nushell `/mantle/store` launcher for persistent `noble-iroh-store daemon`.
# Managed declaratively by OnixOS service `noble-iroh-store`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const DATA_DIR = "%{cfg.data_dir}"
const DAEMON_STATUS_PATH = "%{cfg.daemon_status_path}"
const PUBKEY_JSON = "%{cfg.pubkey_json}"
const AUTHOR_ID = "%{cfg.author_id}"
const PEER_EXCHANGE = "%{cfg.peer_exchange}"
const GOSSIP_INTERVAL_MS = "%{std.to_string cfg.gossip_interval_ms}"

def resolve-bin [bin_name: string]: nothing -> string {
  let staged = $"($RUNTIME_BIN_DIR)/($bin_name)"
  if ($staged | path exists) {
    let real_path = (try { $staged | path expand } catch { $staged })
    if not ($real_path | str starts-with "/nix/store/") {
      return $staged
    }
  }
  let hits = (try { glob $"($MANTLE_STORE_DIR)/*/bin/($bin_name)" | sort } catch { [] })
  if ($hits | is-not-empty) {
    return ($hits | last)
  }
  ""
}

def main [] {
  let store_bin = (resolve-bin "noble-iroh-store")
  if ($store_bin | is-empty) {
    error make { msg: $"FAIL-CLOSED: noble-iroh-store binary not found in ($RUNTIME_BIN_DIR) or ($MANTLE_STORE_DIR)" }
  }
  let witness_bin = (resolve-bin "noble-witness-check")
  mut args = [
    "daemon"
    "--data-dir" $DATA_DIR
    "--author" $AUTHOR_ID
    "--gossip-interval-ms" $GOSSIP_INTERVAL_MS
    "--peer-exchange" $PEER_EXCHANGE
    "--status-out" $DAEMON_STATUS_PATH
    "--pubkey-json" $PUBKEY_JSON
  ]
  if ($witness_bin | is-not-empty) {
    $args = ($args | append ["--witness-bin" $witness_bin])
  }
  exec $store_bin ...$args
}
"% in
    {
      output.host = {
        packages = [p.nushell],
        tmpfiles = [
          "d /var/lib/noble-runtime 0755 root root -",
          "d %{cfg.runtime_bin_dir} 0755 root root -",
          "d %{cfg.data_dir} 0755 root root -",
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
          "noble-iroh-store-probe.service" = {
            sections = {
              Unit = {
                Description = "Noble Iroh QUIC World Store telemetry & teleport readiness probe",
                After = ["local-fs.target", "network-online.target", "systemd-tmpfiles-setup.service"],
                Wants = ["network-online.target"],
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                RuntimeDirectory = "noble-iroh-store",
                RuntimeDirectoryMode = "0755",
                RuntimeDirectoryPreserve = "yes",
                ExecStart = "%{nu_bin} --no-config-file %{probe_abs}",
                TimeoutStartSec = "120s",
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                ProtectHome = "true",
                SystemCallArchitectures = "native",
              },
            },
            wanted_by = ["multi-user.target"],
          },
          "noble-iroh-store-probe.timer" = {
            sections = {
              Unit = {
                Description = "Periodic Noble Iroh QUIC World Store telemetry & teleport proof refresh",
              },
              Timer = {
                OnBootSec = "2min",
                OnUnitActiveSec = cfg.probe_interval,
                RandomizedDelaySec = "30s",
                Unit = "noble-iroh-store-probe.service",
              },
            },
            wanted_by = ["timers.target"],
          },
          "noble-iroh-store.service" = {
            sections = {
              Unit = {
                Description = "Noble Zero-Trust Distributed World Store gossip & teleport daemon over Iroh QUIC",
                After = ["local-fs.target", "network-online.target", "noble-iroh-store-probe.service"],
                Wants = ["network-online.target", "noble-iroh-store-probe.service"],
                ConditionPathExists = cfg.pubkey_json,
              },
              Service = {
                Type = "simple",
                RuntimeDirectory = "noble-iroh-store",
                RuntimeDirectoryMode = "0755",
                RuntimeDirectoryPreserve = "yes",
                StateDirectory = "noble-iroh-store",
                StateDirectoryMode = "0755",
                ExecStart = "%{nu_bin} --no-config-file %{run_abs}",
                Restart = "on-failure",
                RestartSec = "5s",
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                ProtectSystem = "strict",
                ProtectHome = "true",
                ReadWritePaths = [cfg.data_dir, "/run/noble-iroh-store"],
                RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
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
        name = "onix-core/noble-iroh-store",
        description = "Declarative OnixOS Noble Iroh QUIC World Store telemetry, teleport readiness probe, and gossip daemon writing /run/noble-iroh-store/proof.json.",
        categories = ["onixos", "noble-lang", "iroh", "networking"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Runs Linux systemd units for Iroh QUIC World Store telemetry and teleport readiness.",
          },
        ],
      },
      packages = ["nushell"],
      roles.host = {
        mantle_store_dir | MantleStoreDir | default = "/mantle/store",
        unified_state_dir | UnifiedStateDir | default = "/var/lib/kiln-mantle/state",
        runtime_bin_dir | PersistentDir | default = "/var/lib/noble-runtime/bin",
        data_dir | PersistentDir | default = "/var/lib/noble-iroh-store",
        proof_path | RuntimePath | default = "/run/noble-iroh-store/proof.json",
        daemon_status_path | RuntimePath | default = "/run/noble-iroh-store/daemon-status.json",
        pubkey_json | CleanAbsPath | default = "/etc/noble-execd/root-pubkey.json",
        author_id | AuthorId | default = "local-node",
        peer_exchange | PeerExchangePolicy | default = "direct",
        gossip_interval_ms | Number | default = 5000,
        probe_interval | SystemdDuration | default = "30min",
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
              service = "noble-iroh-store",
              role_name = 'host,
              instance_name = "noble-iroh-store",
              machine_name = "aspen2",
              settings = defaults,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let host = out.host | onix.host.HostOutput in
      let probe_svc = host.units."noble-iroh-store-probe.service".sections.Service in
      let daemon_svc = host.units."noble-iroh-store.service".sections.Service in
      let probe_nu = host.files."noble-iroh-store/probe-iroh-store.nu" in
      let run_nu = host.files."noble-iroh-store/run-iroh-store.nu" in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials out,
        credentials.assert_zero_clan_vars out,
        probe_svc.Type == "oneshot",
        probe_svc.RemainAfterExit == "yes",
        probe_svc.RuntimeDirectory == "noble-iroh-store",
        probe_svc.RuntimeDirectoryPreserve == "yes",
        daemon_svc.Type == "simple",
        daemon_svc.RuntimeDirectory == "noble-iroh-store",
        daemon_svc.RuntimeDirectoryPreserve == "yes",
        probe_nu.mode == "0755",
        run_nu.mode == "0755",
        std.string.contains "/run/noble-iroh-store/proof.json" probe_nu.text,
        std.string.contains "iroh-quic" probe_nu.text,
        std.string.contains "rsi-market-hotswap" probe_nu.text,
        std.string.contains "str lowercase" probe_nu.text,
        !(std.string.contains "str downcase" probe_nu.text),
        std.string.contains "/mantle/store" probe_nu.text,
        std.string.contains "noble-iroh-store" run_nu.text,
        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/nix/store" }))
          "MantleStorePrefix",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { unified_state_dir | force = "/var/lib/mantle-nix" }))
          "UnifiedMantleStateDir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { proof_path | force = "/tmp/iroh.json" }))
          "proof_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { peer_exchange | force = "broadcast" }))
          "peer_exchange",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { gossip_interval_ms | force = 0 }))
          "gossip_interval_ms",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
