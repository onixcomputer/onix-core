# Declarative OnixOS service module for `noble-ucm-store` —
# Zero-trust content-addressed Noble UCM store and single-endpoint ALPN-multiplexed
# authenticated Iroh QUIC daemon:
#   - `noble-ucm-daemon.service` (single `EndpointId` + single UDP port running
#     `noble-iroh-store ucm-daemon`, multiplexing both `noble-ucm-sync/v1` and
#     `noble-ucm-cache-sync/v1`, with native `/etc/kiln/iroh-fleet.json` discovery/
#     allowlist and optional private HTTPS `relay_url`)
#   - `noble-ucm-gc.{service,timer}` (bounded shallow-history compaction via `noble ucm gc --keep-last`)
#   - `noble-ucm-health-probe.{service,timer}` (Prometheus textfile telemetry via `ucm-health`
#     probing both ALPNs against `/run/noble-ucm/ucm-daemon.addr.json`)
#
# Resolves `noble` and `noble-iroh-store` strictly from `runtime_bin_dir`
# (`/var/lib/noble-runtime/bin`, rejecting symlinks into `/nix/store/`) or
# `/mantle/store/*/bin/` (zero `/nix/store` hardcoded paths, zero Bash, zero Python).
#
# Fail-closed compile-time Nickel contracts mirror `noble-lang`'s
# `TransportBindProfile::AuthenticatedBind` invariants: non-loopback binds
# require a persisted 0600 Ed25519 key and either non-empty `allowed_peers` or
# non-empty `fleet_json_path` (`E_TRANSPORT_AUTH_REQUIRED`), optional `relay_url`
# must use `https://` (zero unencrypted `http://`), default strictly `read-only`,
# and when `fleet_json_path` is empty every `allow_push_peers` entry must be an
# explicit subset of `allowed_peers`.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let ca_contracts = import "../lib/ca-store-contracts.ncl" in

  let is_clean_abs_path = fun s =>
    std.is_string s
    && std.string.length s > 1
    && std.string.is_match "^/[A-Za-z0-9._/-]+$" s
    && !(std.string.is_match "/$" s)
    && !(std.string.contains ".." s)
    && !(std.string.contains "//" s)
    && !(credentials.is_forbidden_secret_path s)
    && !(s == "/nix/store" || std.string.is_match "^/nix/store/" s)
  in

  let is_persistent_path = fun s =>
    is_clean_abs_path s
    && disk_headroom.parent_dir s != "/"
    && !(s == "/tmp" || std.string.is_match "^/tmp/" s)
    && !(s == "/var/tmp" || std.string.is_match "^/var/tmp/" s)
    && !(s == "/run" || std.string.is_match "^/run/" s)
  in

  let is_optional_clean_abs_path = fun s =>
    std.is_string s && (std.string.length s == 0 || is_clean_abs_path s)
  in

  let is_optional_relay_url = fun s =>
    std.is_string s
    && (
      std.string.length s == 0
      || std.string.is_match "^https://[A-Za-z0-9._:/-]+$" s
    )
  in

  let is_bind_addr = fun s =>
    std.is_string s
    && (
      std.string.is_match "^\\[[0-9A-Fa-f:.]+\\]:[1-9][0-9]{0,4}$" s
      || std.string.is_match "^[A-Za-z0-9._-]+:[1-9][0-9]{0,4}$" s
    )
  in

  let is_loopback_bind = fun addr =>
    std.string.is_match "^127\\." addr
    || std.string.is_match "^\\[::1\\]:" addr
    || std.string.is_match "^localhost:" addr
  in

  let extract_bind_host = fun addr =>
    if std.string.is_match "^\\[" addr then
      let parts = std.string.split "]" addr in
      "%{std.array.first parts}]"
    else
      std.array.first (std.string.split ":" addr)
  in

  let is_peer_id = fun s =>
    std.is_string s
    && std.string.length s >= 1
    && std.string.length s <= 128
    && std.string.is_match "^[A-Za-z0-9._-]+$" s
  in

  let is_push_mode = fun s =>
    std.is_string s && (s == "read-only" || s == "allow-authorized-peers")
  in

  let is_systemd_duration = fun s =>
    std.is_string s
    && std.string.is_match "^[1-9][0-9]*(s|sec|m|min|h|hr|d)$" s
  in

  let is_memory_limit = fun s =>
    std.is_string s
    && std.string.is_match "^[1-9][0-9]*([KMGT]|%)$" s
  in

  let is_cpu_quota = fun s =>
    std.is_string s
    && std.string.is_match "^[1-9][0-9]*%$" s
  in

  let dedup_strings = fun xs =>
    xs
    |> std.array.fold_left
      (fun acc item =>
        if std.array.elem item acc then acc else acc @ [item]
      )
      []
  in

  let nu_string_list = fun xs =>
    "[" ++ (xs |> std.array.map disk_headroom.nu_quote |> std.string.join ", ") ++ "]"
  in

  let _validate_settings_impl = fun cfg =>
    let non_loopback = !(is_loopback_bind cfg.bind_addr) in
    let has_fleet_json =
      std.is_string cfg.fleet_json_path && std.string.length cfg.fleet_json_path > 0
    in
    let push_subset_ok =
      cfg.allow_push_peers
      |> std.array.all (fun p => std.array.elem p cfg.allowed_peers)
    in
    if !(ca_contracts.is_mantle_store_prefix cfg.mantle_store_dir) then
      'Error {
        message = "noble-ucm-store: mantle_store_dir '%{cfg.mantle_store_dir}' must satisfy MantleStorePrefix ('/mantle/store')",
      }
    else if !(is_persistent_path cfg.runtime_bin_dir) then
      'Error {
        message = "noble-ucm-store: runtime_bin_dir '%{cfg.runtime_bin_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_persistent_path cfg.store_dir) then
      'Error {
        message = "noble-ucm-store: store_dir '%{cfg.store_dir}' must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_persistent_path cfg.secret_key_file) then
      'Error {
        message = "noble-ucm-store: secret_key_file '%{cfg.secret_key_file}' must be a clean persistent absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_persistent_path cfg.prometheus_textfile_dir) then
      'Error {
        message = "noble-ucm-store: prometheus_textfile_dir '%{cfg.prometheus_textfile_dir}' must be a clean persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets",
      }
    else if !(is_optional_clean_abs_path cfg.fleet_json_path) then
      'Error {
        message = "noble-ucm-store: fleet_json_path '%{cfg.fleet_json_path}' must be empty or a clean absolute path outside /nix/store and /run/secrets",
      }
    else if !(is_optional_relay_url cfg.relay_url) then
      'Error {
        message = "noble-ucm-store: relay_url '%{cfg.relay_url}' must be empty or an https:// URL matching ^https://[A-Za-z0-9._:/-]+$ (unencrypted http:// is forbidden)",
      }
    else if !(is_optional_clean_abs_path cfg.lms_release_pubkey_file) then
      'Error {
        message = "noble-ucm-store: lms_release_pubkey_file '%{cfg.lms_release_pubkey_file}' must be empty or a clean absolute path outside /nix/store and /run/secrets",
      }
    else if !(is_bind_addr cfg.bind_addr) then
      'Error {
        message = "noble-ucm-store: bind_addr '%{cfg.bind_addr}' must be a valid host:port address",
      }
    else if !(std.array.all is_peer_id cfg.allowed_peers) then
      'Error {
        message = "noble-ucm-store: every allowed_peers entry must be a non-empty safe peer identifier",
      }
    else if !(std.array.all is_peer_id cfg.allow_push_peers) then
      'Error {
        message = "noble-ucm-store: every allow_push_peers entry must be a non-empty safe peer identifier",
      }
    else if non_loopback && std.array.length cfg.allowed_peers == 0 && !has_fleet_json then
      'Error {
        message = "noble-ucm-store: non-loopback bind_addr ('%{cfg.bind_addr}') requires non-empty allowed_peers or fleet_json_path (E_TRANSPORT_AUTH_REQUIRED)",
      }
    else if !(is_push_mode cfg.push_mode) then
      'Error {
        message = "noble-ucm-store: push_mode '%{cfg.push_mode}' must be 'read-only' or 'allow-authorized-peers'",
      }
    else if cfg.push_mode == "allow-authorized-peers" && std.array.length cfg.allow_push_peers == 0 then
      'Error {
        message = "noble-ucm-store: push_mode = 'allow-authorized-peers' requires at least one allow_push_peers entry",
      }
    else if cfg.push_mode == "allow-authorized-peers" && !has_fleet_json && !push_subset_ok then
      'Error {
        message = "noble-ucm-store: every allow_push_peers entry must also be present in allowed_peers when fleet_json_path is empty",
      }
    else if !(disk_headroom.is_positive_int cfg.gc_keep_last) || cfg.gc_keep_last > 4096 then
      'Error {
        message = "noble-ucm-store: gc_keep_last must be an integer in 1..=4096",
      }
    else if !(disk_headroom.is_valid_schedule cfg.gc_schedule) then
      'Error {
        message = "noble-ucm-store: gc_schedule '%{cfg.gc_schedule}' must be a valid systemd OnCalendar expression",
      }
    else if !(is_systemd_duration cfg.health_probe_interval) then
      'Error {
        message = "noble-ucm-store: health_probe_interval '%{cfg.health_probe_interval}' must be a valid positive systemd duration",
      }
    else if !(is_memory_limit cfg.memory_max) then
      'Error {
        message = "noble-ucm-store: memory_max '%{cfg.memory_max}' must be a valid systemd MemoryMax value (e.g. '2G')",
      }
    else if !(is_cpu_quota cfg.cpu_quota) then
      'Error {
        message = "noble-ucm-store: cpu_quota '%{cfg.cpu_quota}' must be a valid systemd CPUQuota percentage (e.g. '200%')",
      }
    else
      'Ok
  in

  let MantleStoreDir = ca_contracts.MantleStorePrefix in
  let PersistentPath = std.contract.from_predicate is_persistent_path in
  let OptionalCleanAbsPath = std.contract.from_predicate is_optional_clean_abs_path in
  let OptionalRelayUrl = std.contract.from_predicate is_optional_relay_url in
  let BindAddr = std.contract.from_predicate is_bind_addr in
  let PeerId = std.contract.from_predicate is_peer_id in
  let PushMode = std.contract.from_predicate is_push_mode in
  let SystemdDuration = std.contract.from_predicate is_systemd_duration in
  let MemoryLimit = std.contract.from_predicate is_memory_limit in
  let CpuQuota = std.contract.from_predicate is_cpu_quota in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let service_name = "noble-ucm" in
    let probe_key_file = "/var/lib/%{service_name}/health-probe-ed25519.key" in
    let probe_peer_id_file = "/var/lib/%{service_name}/health-probe.peer-id" in
    let daemon_addr_file = "/run/%{service_name}/ucm-daemon.addr.json" in

    let non_loopback = !(is_loopback_bind cfg.bind_addr) in
    let has_fleet_json = std.string.length cfg.fleet_json_path > 0 in
    let use_auth_bind = non_loopback || (std.array.length cfg.allowed_peers > 0) || has_fleet_json in

    let probe_bind_addr = "%{extract_bind_host cfg.bind_addr}:0" in

    let use_auth_bind_lit = if use_auth_bind then "true" else "false" in
    let auto_generate_key_lit = if cfg.auto_generate_key then "true" else "false" in
    let health_probe_enable_lit = if cfg.health_probe_enable then "true" else "false" in
    let allowed_peers_lit = nu_string_list cfg.allowed_peers in
    let allow_push_peers_lit = nu_string_list cfg.allow_push_peers in

    let preflight_rel = "noble-ucm-store/preflight.nu" in
    let preflight_abs = "/etc/%{preflight_rel}" in
    let daemon_rel = "noble-ucm-store/daemon.nu" in
    let daemon_abs = "/etc/%{daemon_rel}" in
    let gc_rel = "noble-ucm-store/gc.nu" in
    let gc_abs = "/etc/%{gc_rel}" in
    let health_probe_rel = "noble-ucm-store/health-probe.nu" in
    let health_probe_abs = "/etc/%{health_probe_rel}" in

    let preflight_script = m%"
#!%{nu_bin}
# Pure-Nushell preflight initializer for `noble-ucm-daemon.service`.
# Managed declaratively by OnixOS service `noble-ucm-store`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const STORE_DIR = "%{cfg.store_dir}"
const SECRET_KEY_FILE = "%{cfg.secret_key_file}"
const FLEET_JSON_PATH = "%{cfg.fleet_json_path}"
const PROBE_KEY_FILE = "%{probe_key_file}"
const PROBE_PEER_ID_FILE = "%{probe_peer_id_file}"
const LMS_RELEASE_PUBKEY_FILE = "%{cfg.lms_release_pubkey_file}"
const AUTO_GENERATE_KEY = %{auto_generate_key_lit}
const HEALTH_PROBE_ENABLE = %{health_probe_enable_lit}
const USE_AUTH_BIND = %{use_auth_bind_lit}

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

def main []: nothing -> nothing {
  let noble_bin = (resolve-bin "noble")
  if ($noble_bin | is-empty) {
    error make { msg: $"FAIL-CLOSED: noble binary not found in ($RUNTIME_BIN_DIR) or ($MANTLE_STORE_DIR)" }
  }
  let iroh_bin = (resolve-bin "noble-iroh-store")
  if ($iroh_bin | is-empty) {
    error make { msg: $"FAIL-CLOSED: noble-iroh-store binary not found in ($RUNTIME_BIN_DIR) or ($MANTLE_STORE_DIR)" }
  }

  mkdir $STORE_DIR
  let main_head = $"($STORE_DIR)/ucm-branches/main.head"
  if not ($main_head | path exists) {
    let init_res = (^$noble_bin ucm init --store $STORE_DIR --json | complete)
    if $init_res.exit_code != 0 {
      error make { msg: $"noble-ucm-store preflight: noble ucm init failed: ($init_res.stderr | str trim)" }
    }
  }

  if $AUTO_GENERATE_KEY {
    let key_parent = ($SECRET_KEY_FILE | path dirname)
    mkdir $key_parent
    if not ($SECRET_KEY_FILE | path exists) {
      let kg_res = (^$iroh_bin ucm-keygen --out $SECRET_KEY_FILE --json | complete)
      if $kg_res.exit_code != 0 {
        error make { msg: $"noble-ucm-store preflight: ucm-keygen failed: ($kg_res.stderr | str trim)" }
      }
    }
  }

  if $HEALTH_PROBE_ENABLE and $USE_AUTH_BIND {
    let probe_id_missing = if ($PROBE_PEER_ID_FILE | path exists) {
      (try { open --raw $PROBE_PEER_ID_FILE | str trim | is-empty } catch { true })
    } else {
      true
    }
    if (not ($PROBE_KEY_FILE | path exists)) or $probe_id_missing {
      mkdir ($PROBE_KEY_FILE | path dirname)
      let pk_res = (^$iroh_bin ucm-keygen --out $PROBE_KEY_FILE --force --json | complete)
      if $pk_res.exit_code != 0 {
        error make { msg: $"noble-ucm-store preflight: probe ucm-keygen failed: ($pk_res.stderr | str trim)" }
      }
      let parsed = (try { $pk_res.stdout | from json } catch { null })
      let ep_id = if $parsed != null {
        ($parsed | get -o endpoint_id | default "" | str trim | str lowercase)
      } else {
        ""
      }
      if ($ep_id | is-empty) {
        error make { msg: "noble-ucm-store preflight: ucm-keygen JSON missing endpoint_id" }
      }
      let tmp_peer = $"($PROBE_PEER_ID_FILE).tmp.($nu.pid)"
      $"($ep_id)\n" | save --force $tmp_peer
      mv -f $tmp_peer $PROBE_PEER_ID_FILE
    }
  }

  if ($FLEET_JSON_PATH | is-not-empty) {
    if not ($FLEET_JSON_PATH | path exists) {
      error make { msg: $"FAIL-CLOSED: fleet_json_path missing at ($FLEET_JSON_PATH)" }
    }
    let fleet_read = (try { open --raw $FLEET_JSON_PATH | is-not-empty } catch { false })
    if not $fleet_read {
      error make { msg: $"FAIL-CLOSED: fleet_json_path unreadable or empty at ($FLEET_JSON_PATH)" }
    }
  }

  if ($LMS_RELEASE_PUBKEY_FILE | is-not-empty) {
    if not ($LMS_RELEASE_PUBKEY_FILE | path exists) {
      error make { msg: $"FAIL-CLOSED: lms_release_pubkey_file missing at ($LMS_RELEASE_PUBKEY_FILE)" }
    }
    let pub_read = (try { open --raw $LMS_RELEASE_PUBKEY_FILE | is-not-empty } catch { false })
    if not $pub_read {
      error make { msg: $"FAIL-CLOSED: lms_release_pubkey_file unreadable or empty at ($LMS_RELEASE_PUBKEY_FILE)" }
    }
  }
}
"% in

    let daemon_script = m%"
#!%{nu_bin}
# Pure-Nushell `/mantle/store` launcher & atomic banner-capture wrapper for `noble-ucm-daemon.service`.
# Single ALPN-multiplexed Iroh QUIC endpoint serving `noble-ucm-sync/v1` and `noble-ucm-cache-sync/v1`.
# Managed declaratively by OnixOS service `noble-ucm-store`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const STORE_DIR = "%{cfg.store_dir}"
const BIND_ADDR = "%{cfg.bind_addr}"
const SECRET_KEY_FILE = "%{cfg.secret_key_file}"
const FLEET_JSON_PATH = "%{cfg.fleet_json_path}"
const RELAY_URL = "%{cfg.relay_url}"
const PROBE_PEER_ID_FILE = "%{probe_peer_id_file}"
const ADDR_FILE = "%{daemon_addr_file}"
const PUSH_MODE = "%{cfg.push_mode}"
const USE_AUTH_BIND = %{use_auth_bind_lit}
const HEALTH_PROBE_ENABLE = %{health_probe_enable_lit}
const ALLOWED_PEERS = %{allowed_peers_lit}
const ALLOW_PUSH_PEERS = %{allow_push_peers_lit}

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
  let iroh_bin = (resolve-bin "noble-iroh-store")
  if ($iroh_bin | is-empty) {
    error make { msg: $"FAIL-CLOSED: noble-iroh-store binary not found in ($RUNTIME_BIN_DIR) or ($MANTLE_STORE_DIR)" }
  }

  mut args = [
    "ucm-daemon"
    "--store-dir" $STORE_DIR
  ]
  if $USE_AUTH_BIND {
    $args = ($args | append [
      "--bind-addr" $BIND_ADDR
      "--secret-key-file" $SECRET_KEY_FILE
    ])
    if ($FLEET_JSON_PATH | is-not-empty) {
      $args = ($args | append ["--fleet-json" $FLEET_JSON_PATH])
    }
    for peer in $ALLOWED_PEERS {
      $args = ($args | append ["--allow-peer" $peer])
    }
    if $HEALTH_PROBE_ENABLE and ($PROBE_PEER_ID_FILE | path exists) {
      let probe_peer_id = (try { open --raw $PROBE_PEER_ID_FILE | str trim | str lowercase } catch { "" })
      if ($probe_peer_id | is-not-empty) {
        $args = ($args | append ["--allow-peer" $probe_peer_id])
      }
    }
  }
  if ($RELAY_URL | is-not-empty) {
    $args = ($args | append ["--relay-url" $RELAY_URL])
  }
  if $PUSH_MODE == "read-only" {
    $args = ($args | append "--read-only")
  } else {
    for peer in $ALLOW_PUSH_PEERS {
      $args = ($args | append ["--allow-push-peer" $peer])
    }
  }

  ^$iroh_bin ...$args
  | lines
  | enumerate
  | each { |row|
      print $row.item
      if $row.index == 0 {
        let parsed = (try { $row.item | from json } catch { null })
        if $parsed != null {
          let endpoint_addr = ($parsed | get -o endpoint_addr)
          if $endpoint_addr != null {
            let tmp_addr = $"($ADDR_FILE).tmp.($nu.pid)"
            ($endpoint_addr | to json --raw) + "\n" | save --force $tmp_addr
            mv -f $tmp_addr $ADDR_FILE
          }
        }
      }
    }
  | ignore
}
"% in

    let gc_script = m%"
#!%{nu_bin}
# Pure-Nushell `/mantle/store` launcher for `noble-ucm-gc.service`.
# Managed declaratively by OnixOS service `noble-ucm-store`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const STORE_DIR = "%{cfg.store_dir}"
const GC_KEEP_LAST = "%{std.to_string cfg.gc_keep_last}"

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
  let noble_bin = (resolve-bin "noble")
  if ($noble_bin | is-empty) {
    error make { msg: $"FAIL-CLOSED: noble binary not found in ($RUNTIME_BIN_DIR) or ($MANTLE_STORE_DIR)" }
  }
  exec $noble_bin ucm gc --store $STORE_DIR --keep-last $GC_KEEP_LAST --json
}
"% in

    let health_probe_script = m%"
#!%{nu_bin}
# Pure-Nushell Prometheus textfile telemetry probe for `noble-ucm-store`.
# Probes both ALPNs (`noble-ucm-sync/v1` and `noble-ucm-cache-sync/v1`) against
# the single ALPN-multiplexed `/run/noble-ucm/ucm-daemon.addr.json` endpoint.
# Managed declaratively by OnixOS service `noble-ucm-store`.

const MANTLE_STORE_DIR = "%{cfg.mantle_store_dir}"
const RUNTIME_BIN_DIR = "%{cfg.runtime_bin_dir}"
const DAEMON_ADDR_FILE = "%{daemon_addr_file}"
const PROBE_KEY_FILE = "%{probe_key_file}"
const PROBE_BIND_ADDR = "%{probe_bind_addr}"
const PROM_TEXTFILE_DIR = "%{cfg.prometheus_textfile_dir}"
const USE_AUTH_BIND = %{use_auth_bind_lit}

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

def probe-endpoint [iroh_bin: string, addr_file: string, probe_bind_addr: string, is_cache: bool]: nothing -> record {
  if ($iroh_bin | is-empty) or (not ($addr_file | path exists)) {
    return { ok: false, served: 0, rejected: 0, blobs: 0, bytes: 0 }
  }
  let addr_doc = (try { open --raw $addr_file | from json } catch { null })
  if $addr_doc == null {
    return { ok: false, served: 0, rejected: 0, blobs: 0, bytes: 0 }
  }
  mut args = ["ucm-health" "--peer-addr-json" $addr_file]
  if $is_cache {
    $args = ($args | append "--cache-server")
  }
  $args = ($args | append "--json")
  if $USE_AUTH_BIND and ($PROBE_KEY_FILE | path exists) {
    let self_id = ($addr_doc | get -o id | default "" | str trim | str lowercase)
    if ($self_id | is-empty) {
      return { ok: false, served: 0, rejected: 0, blobs: 0, bytes: 0 }
    }
    $args = ($args | append [
      "--bind-addr" $probe_bind_addr
      "--secret-key-file" $PROBE_KEY_FILE
      "--allow-peer" $self_id
    ])
  }
  let res = (try { ^$iroh_bin ...$args | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
  if $res.exit_code != 0 {
    return { ok: false, served: 0, rejected: 0, blobs: 0, bytes: 0 }
  }
  let parsed = (try { $res.stdout | from json } catch { null })
  if $parsed == null {
    return { ok: false, served: 0, rejected: 0, blobs: 0, bytes: 0 }
  }
  {
    ok: true
    served: ($parsed | get -o served_requests | default 0)
    rejected: ($parsed | get -o rejected_unauthorized_peers | default 0)
    blobs: ($parsed | get -o blobs_served | default 0)
    bytes: ($parsed | get -o bytes_served | default 0)
  }
}

def main []: nothing -> nothing {
  mkdir $PROM_TEXTFILE_DIR
  let iroh_bin = (resolve-bin "noble-iroh-store")
  mut lines_out = []

  let ucm = (probe-endpoint $iroh_bin $DAEMON_ADDR_FILE $PROBE_BIND_ADDR false)
  if $ucm.ok {
    $lines_out = ($lines_out | append [
      "# HELP noble_ucm_sync_up Whether noble-ucm-daemon answered ucm-health on noble-ucm-sync/v1 (1=up, 0=down)"
      "# TYPE noble_ucm_sync_up gauge"
      "noble_ucm_sync_up 1"
      "# TYPE noble_ucm_sync_served_requests_total counter"
      $"noble_ucm_sync_served_requests_total ($ucm.served)"
      "# TYPE noble_ucm_sync_rejected_unauthorized_peers_total counter"
      $"noble_ucm_sync_rejected_unauthorized_peers_total ($ucm.rejected)"
      "# TYPE noble_ucm_sync_blobs_served_total counter"
      $"noble_ucm_sync_blobs_served_total ($ucm.blobs)"
      "# TYPE noble_ucm_sync_bytes_served_total counter"
      $"noble_ucm_sync_bytes_served_total ($ucm.bytes)"
    ])
  } else {
    $lines_out = ($lines_out | append [
      "# HELP noble_ucm_sync_up Whether noble-ucm-daemon answered ucm-health on noble-ucm-sync/v1 (1=up, 0=down)"
      "# TYPE noble_ucm_sync_up gauge"
      "noble_ucm_sync_up 0"
    ])
  }

  let cache = (probe-endpoint $iroh_bin $DAEMON_ADDR_FILE $PROBE_BIND_ADDR true)
  if $cache.ok {
    $lines_out = ($lines_out | append [
      "# HELP noble_ucm_cache_sync_up Whether noble-ucm-daemon answered ucm-health on noble-ucm-cache-sync/v1 (1=up, 0=down)"
      "# TYPE noble_ucm_cache_sync_up gauge"
      "noble_ucm_cache_sync_up 1"
      "# TYPE noble_ucm_cache_sync_served_requests_total counter"
      $"noble_ucm_cache_sync_served_requests_total ($cache.served)"
      "# TYPE noble_ucm_cache_sync_rejected_unauthorized_peers_total counter"
      $"noble_ucm_cache_sync_rejected_unauthorized_peers_total ($cache.rejected)"
      "# TYPE noble_ucm_cache_sync_blobs_served_total counter"
      $"noble_ucm_cache_sync_blobs_served_total ($cache.blobs)"
      "# TYPE noble_ucm_cache_sync_bytes_served_total counter"
      $"noble_ucm_cache_sync_bytes_served_total ($cache.bytes)"
    ])
  } else {
    $lines_out = ($lines_out | append [
      "# HELP noble_ucm_cache_sync_up Whether noble-ucm-daemon answered ucm-health on noble-ucm-cache-sync/v1 (1=up, 0=down)"
      "# TYPE noble_ucm_cache_sync_up gauge"
      "noble_ucm_cache_sync_up 0"
    ])
  }

  let tmp_prom = $"($PROM_TEXTFILE_DIR)/.noble_ucm.prom.($nu.pid)"
  let dst_prom = $"($PROM_TEXTFILE_DIR)/noble_ucm.prom"
  try {
    (($lines_out | str join "\n") + "\n") | save --force $tmp_prom
    mv -f $tmp_prom $dst_prom
  } catch { |err|
    if ($tmp_prom | path exists) {
      try { rm -f $tmp_prom } catch { }
    }
    error make { msg: $"noble-ucm-health-probe: failed to write ($dst_prom): ($err.msg)" }
  }
}
"% in

    let secret_key_dir = disk_headroom.parent_dir cfg.secret_key_file in
    let uses_default_prom_dir = cfg.health_probe_enable && cfg.prometheus_textfile_dir == "/var/lib/prometheus-node-exporter-text-files" in
    let daemon_rw_paths = dedup_strings [
      cfg.store_dir,
      secret_key_dir,
      "/var/lib/%{service_name}",
      "/run/%{service_name}",
    ]
    in
    let gc_rw_paths = dedup_strings [
      cfg.store_dir,
      "/var/lib/%{service_name}",
    ]
    in
    let common_hardening = {
      User = service_name,
      Group = service_name,
      UMask = "0077",
      NoNewPrivileges = true,
      PrivateTmp = true,
      ProtectSystem = "strict",
      ProtectHome = true,
      ProtectKernelTunables = true,
      ProtectKernelModules = true,
      ProtectControlGroups = true,
      RestrictNamespaces = true,
      LockPersonality = true,
      SystemCallArchitectures = "native",
      RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
      MemoryMax = cfg.memory_max,
      CPUQuota = cfg.cpu_quota,
    }
    in
    let daemon_state_and_runtime = {
      StateDirectory = service_name,
      StateDirectoryMode = "0700",
      RuntimeDirectory = service_name,
      RuntimeDirectoryMode = "0750",
      RuntimeDirectoryPreserve = "yes",
      ReadWritePaths = daemon_rw_paths,
    }
    in

    let base_files = {
      "%{preflight_rel}" = {
        text = preflight_script,
        mode = "0755",
      },
      "%{daemon_rel}" = {
        text = daemon_script,
        mode = "0755",
      },
    }
    in
    let gc_files =
      if cfg.gc_enable then
        {
          "%{gc_rel}" = {
            text = gc_script,
            mode = "0755",
          },
        }
      else
        {}
    in
    let probe_files =
      if cfg.health_probe_enable then
        {
          "%{health_probe_rel}" = {
            text = health_probe_script,
            mode = "0755",
          },
        }
      else
        {}
    in

    let daemon_units = {
      "noble-ucm-daemon.service" = {
        sections = {
          Unit = {
            Description = "Noble UCM Unified ALPN-Multiplexed Authenticated Iroh QUIC Daemon",
            After = ["local-fs.target", "network-online.target", "systemd-tmpfiles-setup.service"],
            Wants = ["network-online.target"],
          },
          Service =
            common_hardening
            & daemon_state_and_runtime
            & {
              Type = "simple",
              ExecStartPre = "%{nu_bin} --no-config-file %{preflight_abs}",
              ExecStart = "%{nu_bin} --no-config-file %{daemon_abs}",
              Restart = "always",
              RestartSec = "5s",
            },
        },
        wanted_by = ["multi-user.target"],
      },
    }
    in
    let gc_units =
      if cfg.gc_enable then
        {
          "noble-ucm-gc.service" = {
            sections = {
              Unit = {
                Description = "Noble UCM Unified Store GC & Bounded Shallow History Compaction",
                After = ["local-fs.target", "systemd-tmpfiles-setup.service"],
              },
              Service =
                common_hardening
                & {
                  Type = "oneshot",
                  StateDirectory = service_name,
                  StateDirectoryMode = "0700",
                  Nice = 19,
                  IOSchedulingClass = "idle",
                  CPUSchedulingPolicy = "idle",
                  ReadWritePaths = gc_rw_paths,
                  ExecStart = "%{nu_bin} --no-config-file %{gc_abs}",
                },
            },
          },
          "noble-ucm-gc.timer" = {
            sections = {
              Unit = {
                Description = "Periodic Noble UCM Unified Store GC Timer",
              },
              Timer = {
                OnCalendar = cfg.gc_schedule,
                RandomizedDelaySec = "15m",
                Persistent = true,
                Unit = "noble-ucm-gc.service",
              },
            },
            wanted_by = ["timers.target"],
          },
        }
      else
        {}
    in
    let health_probe_service_extra =
      if uses_default_prom_dir then
        { SupplementaryGroups = ["node-exporter"] }
      else
        {}
    in
    let probe_units =
      if cfg.health_probe_enable then
        {
          "noble-ucm-health-probe.service" = {
            sections = {
              Unit = {
                Description = "Noble UCM Health Telemetry Exporter (Prometheus Textfile)",
                After = ["local-fs.target", "network-online.target", "systemd-tmpfiles-setup.service"],
              },
              Service =
                common_hardening
                & {
                  Type = "oneshot",
                  UMask | force = "0022",
                  ReadOnlyPaths = ["/run/%{service_name}", "/var/lib/%{service_name}"],
                  ReadWritePaths = [cfg.prometheus_textfile_dir],
                  ExecStart = "%{nu_bin} --no-config-file %{health_probe_abs}",
                }
                & health_probe_service_extra,
            },
          },
          "noble-ucm-health-probe.timer" = {
            sections = {
              Unit = {
                Description = "Periodic Noble UCM Health Probe Timer",
              },
              Timer = {
                OnBootSec = "1m",
                OnUnitActiveSec = cfg.health_probe_interval,
                Unit = "noble-ucm-health-probe.service",
              },
            },
            wanted_by = ["timers.target"],
          },
        }
      else
        {}
    in

    let extra_key_tmpfiles =
      if secret_key_dir != "/var/lib/%{service_name}" && secret_key_dir != cfg.store_dir then
        ["d %{secret_key_dir} 0700 %{service_name} %{service_name} -"]
      else
        []
    in
    let prom_tmpfiles =
      if !cfg.health_probe_enable then
        []
      else if uses_default_prom_dir then
        ["d /var/lib/prometheus-node-exporter-text-files 0775 node-exporter node-exporter -"]
      else
        ["d %{cfg.prometheus_textfile_dir} 0755 %{service_name} %{service_name} -"]
    in
    let groups_rec =
      {
        "%{service_name}" = {},
      }
      & (if uses_default_prom_dir then { "node-exporter" = {} } else {})
    in
    let bind_port =
      let parts = std.string.split ":" cfg.bind_addr in
      std.string.to_number (std.array.last parts)
    in
    let firewall_rec =
      if non_loopback then
        { firewall = { allowed_udp_ports = [bind_port] } }
      else
        {}
    in
    {
      output.host =
        {
          packages = [p.nushell],
          groups = groups_rec,
          users."%{service_name}" = {
            group = service_name,
            home = "/var/lib/%{service_name}",
            description = "Noble UCM Content-Addressed Store & Authenticated Iroh QUIC Service User",
            extra_groups = if uses_default_prom_dir then ["node-exporter"] else [],
          },
          tmpfiles = dedup_strings (
            [
              "d /var/lib/noble-runtime 0755 root root -",
              "d %{cfg.runtime_bin_dir} 0755 root root -",
              "d /var/lib/%{service_name} 0700 %{service_name} %{service_name} -",
              "d %{cfg.store_dir} 0700 %{service_name} %{service_name} -",
            ]
            @ extra_key_tmpfiles
            @ prom_tmpfiles
          ),
          files = base_files & gc_files & probe_files,
          units = daemon_units & gc_units & probe_units,
        }
        & firewall_rec,
    }
  in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/noble-ucm-store",
        description = "Declarative OnixOS zero-trust content-addressed Noble UCM store, single-endpoint ALPN-multiplexed authenticated Iroh QUIC daemon (noble-ucm-sync/v1 + noble-ucm-cache-sync/v1), bounded GC compaction, and Prometheus textfile health probe.",
        categories = ["onixos", "noble-lang", "iroh", "security", "networking"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Runs hardened Linux systemd services and timers for single-endpoint ALPN-multiplexed Noble UCM & NPC1 QUIC sync.",
          },
        ],
      },
      packages = ["nushell"],
      roles.host = {
        mantle_store_dir | MantleStoreDir | default = "/mantle/store",
        runtime_bin_dir | PersistentPath | default = "/var/lib/noble-runtime/bin",
        store_dir | PersistentPath | default = "/var/lib/noble-ucm/store",
        bind_addr | BindAddr | default = "127.0.0.1:9441",
        secret_key_file | PersistentPath | default = "/var/lib/noble-ucm/iroh-ed25519.key",
        auto_generate_key | Bool | default = true,
        fleet_json_path | OptionalCleanAbsPath | default = "",
        relay_url | OptionalRelayUrl | default = "",
        allowed_peers | Array PeerId | default = [],
        push_mode | PushMode | default = "read-only",
        allow_push_peers | Array PeerId | default = [],
        lms_release_pubkey_file | OptionalCleanAbsPath | default = "",
        gc_enable | Bool | default = true,
        gc_keep_last | Number | default = 64,
        gc_schedule | disk_headroom.SystemdCalendar | default = "daily",
        health_probe_enable | Bool | default = true,
        health_probe_interval | SystemdDuration | default = "1m",
        prometheus_textfile_dir | PersistentPath | default = "/var/lib/prometheus-node-exporter-text-files",
        memory_max | MemoryLimit | default = "2G",
        cpu_quota | CpuQuota | default = "200%",
      },
    },

    impl = host_impl,

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        nushell = "/mantle/store/00000000000000000000000000000000-nushell-0.116.1",
      }
      in
      let run_with = fun cfg_in =>
        (
          host_impl (
            onix.testing.mock_args {
              service = "noble-ucm-store",
              role_name = 'host,
              instance_name = "noble-ucm-store",
              machine_name = "aspen2",
              settings = cfg_in,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out = run_with defaults in
      let host = out.host | onix.host.HostOutput in
      let daemon_svc = host.units."noble-ucm-daemon.service".sections.Service in
      let gc_svc = host.units."noble-ucm-gc.service".sections.Service in
      let gc_timer = host.units."noble-ucm-gc.timer".sections.Timer in
      let health_svc = host.units."noble-ucm-health-probe.service".sections.Service in
      let health_timer = host.units."noble-ucm-health-probe.timer".sections.Timer in
      let preflight_nu = host.files."noble-ucm-store/preflight.nu" in
      let daemon_nu = host.files."noble-ucm-store/daemon.nu" in
      let gc_nu = host.files."noble-ucm-store/gc.nu" in
      let health_nu = host.files."noble-ucm-store/health-probe.nu" in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let fleet_lan_out =
        run_with (
          defaults
          & {
            bind_addr | force = "192.168.1.130:9441",
            fleet_json_path | force = "/etc/kiln/iroh-fleet.json",
            relay_url | force = "https://relay.onix.internal",
          }
        )
      in
      let fleet_lan_host = fleet_lan_out.host | onix.host.HostOutput in
      let fleet_preflight_nu = fleet_lan_host.files."noble-ucm-store/preflight.nu" in
      let fleet_daemon_nu = fleet_lan_host.files."noble-ucm-store/daemon.nu" in
      let fleet_health_nu = fleet_lan_host.files."noble-ucm-store/health-probe.nu" in
      let auth_push_out =
        run_with (
          defaults
          & {
            bind_addr | force = "192.168.1.130:9441",
            allowed_peers | force = ["peer-alpha", "peer-beta"],
            push_mode | force = "allow-authorized-peers",
            allow_push_peers | force = ["peer-alpha"],
          }
        )
      in
      let auth_push_host = auth_push_out.host | onix.host.HostOutput in
      let auth_daemon_nu = auth_push_host.files."noble-ucm-store/daemon.nu" in
      let minimal_out =
        run_with (
          defaults
          & {
            gc_enable | force = false,
            health_probe_enable | force = false,
          }
        )
      in
      let minimal_host = minimal_out.host | onix.host.HostOutput in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      let all_scripts = [
        preflight_nu.text,
        daemon_nu.text,
        gc_nu.text,
        health_nu.text,
      ]
      in
      [
        # Serialization, zero-Nix, and credential hygiene
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials out,
        credentials.assert_zero_clan_vars out,
        credentials.assert_no_dangling_credentials fleet_lan_out,
        credentials.assert_zero_clan_vars fleet_lan_out,
        credentials.assert_no_dangling_credentials auth_push_out,
        credentials.assert_zero_clan_vars auth_push_out,

        # Single ALPN-multiplexed daemon unit exists and legacy dual-daemon units do NOT exist
        std.record.has_field "noble-ucm-daemon.service" host.units,
        !(std.record.has_field "noble-ucm-serve.service" host.units),
        !(std.record.has_field "noble-ucm-cache-serve.service" host.units),
        !(std.record.has_field "noble-ucm-store/serve.nu" host.files),
        !(std.record.has_field "noble-ucm-store/cache-serve.nu" host.files),

        # Daemon & timer unit structure and hardening
        daemon_svc.Type == "simple",
        daemon_svc.User == "noble-ucm",
        daemon_svc.Group == "noble-ucm",
        daemon_svc.RuntimeDirectory == "noble-ucm",
        daemon_svc.RuntimeDirectoryPreserve == "yes",
        daemon_svc.ProtectSystem == "strict",
        daemon_svc.NoNewPrivileges == true,
        daemon_svc.PrivateTmp == true,
        daemon_svc.RestrictNamespaces == true,
        daemon_svc.LockPersonality == true,
        daemon_svc.MemoryMax == "2G",
        daemon_svc.CPUQuota == "200%",
        std.string.contains "/etc/noble-ucm-store/preflight.nu" daemon_svc.ExecStartPre,
        std.string.contains "/etc/noble-ucm-store/daemon.nu" daemon_svc.ExecStart,

        gc_svc.Type == "oneshot",
        gc_svc.Nice == 19,
        gc_svc.IOSchedulingClass == "idle",
        gc_svc.CPUSchedulingPolicy == "idle",
        !(std.record.has_field "RuntimeDirectory" gc_svc),
        gc_timer.OnCalendar == "daily",
        gc_timer.Persistent == true,
        gc_timer.Unit == "noble-ucm-gc.service",

        # Critical: health-probe MUST NOT set RuntimeDirectory (would clobber /run/noble-ucm on exit)
        health_svc.Type == "oneshot",
        !(std.record.has_field "RuntimeDirectory" health_svc),
        health_svc.UMask == "0022",
        health_svc.ProtectSystem == "strict",
        health_svc.NoNewPrivileges == true,
        std.array.elem "/run/noble-ucm" health_svc.ReadOnlyPaths,
        std.array.elem "/var/lib/prometheus-node-exporter-text-files" health_svc.ReadWritePaths,
        health_timer.OnBootSec == "1m",
        health_timer.OnUnitActiveSec == "1m",
        health_timer.Unit == "noble-ucm-health-probe.service",

        # Optional unit toggling
        std.record.has_field "noble-ucm-daemon.service" minimal_host.units,
        !(std.record.has_field "noble-ucm-serve.service" minimal_host.units),
        !(std.record.has_field "noble-ucm-cache-serve.service" minimal_host.units),
        !(std.record.has_field "noble-ucm-gc.service" minimal_host.units),
        !(std.record.has_field "noble-ucm-gc.timer" minimal_host.units),
        !(std.record.has_field "noble-ucm-health-probe.service" minimal_host.units),
        !(std.record.has_field "noble-ucm-health-probe.timer" minimal_host.units),

        # Pure-Nushell script modes, banner capture, zero `str downcase`, and Prometheus metric parity
        preflight_nu.mode == "0755",
        daemon_nu.mode == "0755",
        gc_nu.mode == "0755",
        health_nu.mode == "0755",
        std.array.all (fun s => !(std.string.contains "str downcase" s)) all_scripts,
        std.array.all (fun s => std.string.contains "/mantle/store" s) all_scripts,
        std.string.contains "str lowercase" preflight_nu.text,
        std.string.contains "str lowercase" health_nu.text,
        std.string.contains "ucm init --store" preflight_nu.text,
        std.string.contains "ucm-keygen --out" preflight_nu.text,
        std.string.contains "FLEET_JSON_PATH" preflight_nu.text,
        std.string.contains "\"ucm-daemon\"" daemon_nu.text,
        std.string.contains "/run/noble-ucm/ucm-daemon.addr.json" daemon_nu.text,
        std.string.contains "endpoint_addr" daemon_nu.text,
        std.string.contains "--read-only" daemon_nu.text,
        std.string.contains "ucm gc --store" gc_nu.text,
        std.string.contains "/run/noble-ucm/ucm-daemon.addr.json" health_nu.text,
        std.string.contains "--cache-server" health_nu.text,
        std.string.contains "noble_ucm_sync_up" health_nu.text,
        std.string.contains "noble_ucm_sync_served_requests_total" health_nu.text,
        std.string.contains "noble_ucm_sync_rejected_unauthorized_peers_total" health_nu.text,
        std.string.contains "noble_ucm_sync_blobs_served_total" health_nu.text,
        std.string.contains "noble_ucm_sync_bytes_served_total" health_nu.text,
        std.string.contains "noble_ucm_cache_sync_up" health_nu.text,
        std.string.contains "noble_ucm_cache_sync_served_requests_total" health_nu.text,
        std.string.contains "noble_ucm_cache_sync_rejected_unauthorized_peers_total" health_nu.text,
        std.string.contains "noble_ucm_cache_sync_blobs_served_total" health_nu.text,
        std.string.contains "noble_ucm_cache_sync_bytes_served_total" health_nu.text,
        std.string.contains "noble_ucm.prom" health_nu.text,

        # Direct-LAN fleet_json_path + private HTTPS relay_url positive rendering checks
        std.string.contains "const USE_AUTH_BIND = true" fleet_daemon_nu.text,
        std.string.contains "const FLEET_JSON_PATH = \"/etc/kiln/iroh-fleet.json\"" fleet_daemon_nu.text,
        std.string.contains "const FLEET_JSON_PATH = \"/etc/kiln/iroh-fleet.json\"" fleet_preflight_nu.text,
        std.string.contains "\"--fleet-json\"" fleet_daemon_nu.text,
        std.string.contains "const RELAY_URL = \"https://relay.onix.internal\"" fleet_daemon_nu.text,
        std.string.contains "\"--relay-url\"" fleet_daemon_nu.text,
        std.string.contains "const PROBE_BIND_ADDR = \"192.168.1.130:0\"" fleet_health_nu.text,
        std.string.contains "const USE_AUTH_BIND = true" fleet_health_nu.text,

        # Authenticated explicit peer allowlist + push peer positive checks
        std.string.contains "const USE_AUTH_BIND = true" auth_daemon_nu.text,
        std.string.contains "\"peer-alpha\"" auth_daemon_nu.text,
        std.string.contains "\"peer-beta\"" auth_daemon_nu.text,
        std.string.contains "--allow-push-peer" auth_daemon_nu.text,
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_defaults
            & {
              bind_addr | force = "192.168.1.130:9441",
              fleet_json_path | force = "/etc/kiln/iroh-fleet.json",
              relay_url | force = "https://relay.onix.internal",
            }
          )
        ),
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_defaults
            & {
              bind_addr | force = "192.168.1.130:9441",
              fleet_json_path | force = "/etc/kiln/iroh-fleet.json",
              push_mode | force = "allow-authorized-peers",
              allow_push_peers | force = ["peer-alpha"],
            }
          )
        ),

        # Negative fail-closed compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/nix/store" }))
          "MantleStorePrefix",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { runtime_bin_dir | force = "/nix/store/bad" }))
          "runtime_bin_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { store_dir | force = "/tmp/ucm-store" }))
          "store_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { secret_key_file | force = "/run/secrets/iroh.key" }))
          "secret_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { secret_key_file | force = "/nix/store/abc/iroh.key" }))
          "secret_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { prometheus_textfile_dir | force = "/tmp/prom" }))
          "prometheus_textfile_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { fleet_json_path | force = "/nix/store/bad/fleet.json" }))
          "fleet_json_path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { fleet_json_path | force = "/run/secrets/fleet.json" }))
          "fleet_json_path",
        !(is_optional_relay_url "http://relay.bad"),
        is_optional_relay_url "https://relay.onix.internal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { relay_url | force = "http://relay.bad" }))
          "relay_url",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { bind_addr | force = "0.0.0.0:9441" }))
          "E_TRANSPORT_AUTH_REQUIRED",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { bind_addr | force = "192.168.1.130:9441" }))
          "E_TRANSPORT_AUTH_REQUIRED",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { push_mode | force = "open" }))
          "push_mode",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { push_mode | force = "allow-authorized-peers" }))
          "allow_push_peers",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_defaults
              & {
                allowed_peers | force = ["peer-alpha"],
                push_mode | force = "allow-authorized-peers",
                allow_push_peers | force = ["peer-rogue"],
              }
            )
          )
          "allowed_peers",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { gc_keep_last | force = 0 }))
          "gc_keep_last",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { gc_keep_last | force = 4097 }))
          "gc_keep_last",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
