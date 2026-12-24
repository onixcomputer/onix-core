# Compile-time Nickel contracts enforcing ALL Distributed CA Store Plane
# invariants across all 5 fleet hosts (`aspen1`, `aspen2`, `aspen3`,
# `britton-mac-pro`, `britton-desktop`) at Nickel evaluation time:
#
#   1. Canonical `/mantle/store` prefix (`MantleStorePrefix`) + FUSE3 lazy-store unit
#      + declarative seeded `/etc/mantle-ca/lazy-store-roots.json` (`SeededLazyStoreRoots`)
#   2. Unified host state directory `/var/lib/kiln-mantle/state` (`UnifiedMantleStateDir`)
#      + zero split Mantle state dirs (`NoSplitMantleStateDirs`)
#      + bounded peer timeout 100..=2500ms (`BoundedPeerTimeoutMs`)
#      + Hyperstore quorum >= 2 (`HyperstoreQuorumCount`) + unified systemd/Nu env
#   3. CA-tree (`tree://<blake3>`) workflow & source resolution (`mantle-ratchet-scheduler`)
#   4. Ed25519 UCAN capability enforcement on `mantle-cas-http.service` + Merkle receipt chain
#   5. All 7 canonical replicated control-plane CA roots (`CanonicalReplicatedRoots`)
#   6. Zero Clan `vars/` + `onix-creds-agent` AF_UNIX socket + Aspen Vault + UCAN policy
#   7. Per-host compile-time `LegacySiloBudget` allowlist & zero-headroom cap
#      + `app-state-root` + declarative CA-backed model assets (`CaModelAssets`)
#   8. All-5 fleet convergence & strict JSON-serializability
let credentials = import "credentials.ncl" in
let disk_headroom = import "disk-headroom.ncl" in
let fleet = import "fleet-contracts.ncl" in

let _canonical_store_prefix : String = "/mantle/store" in
let _canonical_state_dir : String = "/var/lib/kiln-mantle/state" in
let _exec_mantle_wrapper_path : String = "/etc/mantle-ca/exec-mantle.nu" in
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
let _min_hyperstore_quorum : Number = 2 in
let _min_peer_timeout_ms : Number = 100 in
let _max_peer_timeout_ms : Number = 2500 in
let _default_peer_timeout_ms : Number = 1500 in
let _min_model_chunk_bytes : Number = 65536 in
let _max_model_chunk_bytes : Number = 67108864 in
let _model_assets_root_name : String = "model-assets-root" in

let _canonical_replicated_roots : Array String = [
  "receipt-chain-head",
  "lattice-store-root",
  "pathinfo-root",
  "tree-main-kiln",
  "tree-main-onix-core",
  "app-state-root",
  "model-assets-root",
]
in

let _forbidden_split_state_dirs : Array String = [
  "/var/lib/kiln-mantle/rust-cache-state",
  "/var/lib/kiln-mantle/mantle-store-state",
  "/var/lib/kiln-mantle/eval-daemon-state",
  "/var/lib/mantle-nix",
  "/root/.local/state/onix",
  "/.local/state/crunch",
]
in

let _legacy_stateful_services : Array String = [
  "borgbackup",
  "docker",
  "grafana",
  "loki",
  "music-assistant",
  "prometheus",
  "radicle-node",
  "syncthing",
]
in

# Zero-headroom per-host legacy host-local stateful silo budgets.
# Ceilings may only decrease; adding any unlisted legacy silo fails Nickel compile time.
let _legacy_silo_budgets = {
  aspen1 = {
    allowed = ["borgbackup", "docker", "radicle-node"],
    max = 3,
  },
  aspen2 = {
    allowed = ["borgbackup", "docker", "grafana", "loki", "music-assistant", "prometheus"],
    max = 6,
  },
  aspen3 = {
    allowed = ["borgbackup", "docker", "prometheus", "radicle-node", "syncthing"],
    max = 5,
  },
  britton-mac-pro = {
    allowed = [],
    max = 0,
  },
  britton-desktop = {
    allowed = ["borgbackup", "docker", "grafana", "loki", "prometheus", "radicle-node", "syncthing"],
    max = 7,
  },
}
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

let _dedup_sorted = fun xs =>
  xs
  |> std.array.fold_left
    (fun acc x => if std.array.elem x acc then acc else acc @ [x])
    []
  |> std.array.sort std.string.compare
in

let _is_mantle_store_prefix = fun v =>
  std.is_string v && v == _canonical_store_prefix
in

let _validate_mantle_store_prefix = fun v =>
  if _is_mantle_store_prefix v then
    'Ok
  else
    'Error {
      message = "MantleStorePrefix violation: expected '%{_canonical_store_prefix}', got '%{std.to_string v}'",
    }
in

let _is_unified_mantle_state_dir = fun v =>
  std.is_string v && v == _canonical_state_dir
in

let _validate_unified_mantle_state_dir = fun v =>
  if _is_unified_mantle_state_dir v then
    'Ok
  else
    'Error {
      message = "UnifiedMantleStateDir violation: expected '%{_canonical_state_dir}' (rejecting legacy /root/.local/state/onix or ~/.local/state/crunch silos), got '%{std.to_string v}'",
    }
in

let _is_bounded_peer_timeout_ms = fun v =>
  std.is_number v
  && std.number.is_integer v
  && v >= _min_peer_timeout_ms
  && v <= _max_peer_timeout_ms
in

let _validate_bounded_peer_timeout_ms = fun v =>
  if _is_bounded_peer_timeout_ms v then
    'Ok
  else
    'Error {
      message = "BoundedPeerTimeoutMs violation: expected integer in %{std.to_string _min_peer_timeout_ms}..=%{std.to_string _max_peer_timeout_ms} ms (eliminating 10s offline-peer stalls), got '%{std.to_string v}'",
    }
in

let _is_valid_root_name = fun v =>
  std.is_string v
  && std.string.length v > 0
  && std.string.length v <= 128
  && !(std.string.contains ".." v)
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]*$" v
in

let _validate_canonical_replicated_roots = fun v =>
  if !(std.is_array v) then
    'Error { message = "CanonicalReplicatedRoots violation: expected an Array of root name strings" }
  else if !(std.array.all _is_valid_root_name v) then
    'Error { message = "CanonicalReplicatedRoots violation: every root name must be a non-empty safe identifier matching ^[A-Za-z0-9][A-Za-z0-9._-]*$" }
  else if _has_duplicates v then
    'Error { message = "CanonicalReplicatedRoots violation: replicated root names must be unique" }
  else
    let missing =
      _canonical_replicated_roots
      |> std.array.filter (fun req => !(std.array.elem req v))
    in
    if std.array.length missing > 0 then
      'Error {
        message = "CanonicalReplicatedRoots violation: missing required control-plane root(s): %{std.string.join ", " missing}",
      }
    else
      'Ok
in

let _is_canonical_replicated_roots = fun v =>
  _validate_canonical_replicated_roots v == 'Ok
in

let _is_hyperstore_quorum_count = fun v =>
  std.is_number v && std.number.is_integer v && v >= _min_hyperstore_quorum
in

let _validate_hyperstore_quorum_count = fun v =>
  if _is_hyperstore_quorum_count v then
    'Ok
  else
    'Error {
      message = "HyperstoreQuorumCount violation: expected integer >= %{std.to_string _min_hyperstore_quorum}, got '%{std.to_string v}'",
    }
in

let _is_safe_ucan_path = fun v =>
  disk_headroom.is_safe_absolute_path v
  && disk_headroom.parent_dir v != "/"
  && !(credentials.is_forbidden_secret_path v)
  && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
  && !(std.string.contains ".." v)
in

let _validate_ucan_path = fun field_name v =>
  if _is_safe_ucan_path v then
    'Ok
  else
    'Error {
      message = "%{field_name}: must be a safe non-root absolute path outside /nix/store and /run/secrets without '..', got '%{std.to_string v}'",
    }
in

let _is_safe_lazy_mount_dir = fun v =>
  disk_headroom.is_safe_absolute_path v
  && std.string.is_match "^/mantle/[^/].*$" v
  && v != _canonical_store_prefix
  && !(std.string.contains ".." v)
  && !(credentials.is_forbidden_secret_path v)
in

let _validate_lazy_mount_dir = fun v =>
  if _is_safe_lazy_mount_dir v then
    'Ok
  else
    'Error {
      message = "lazy_mount_dir: must be a safe absolute path under /mantle/ distinct from /mantle/store without '..', got '%{std.to_string v}'",
    }
in

let _is_valid_lazy_store_path = fun v =>
  disk_headroom.is_safe_absolute_path v
  && !(std.string.contains ".." v)
  && (
    std.string.is_match "^/mantle/store/[^/].*$" v
    || std.string.is_match "^/nix/store/[^/].*$" v
  )
in

let _is_valid_substituter_url = fun v =>
  if !(std.is_string v) || std.string.contains ".." v then
    false
  else if !(std.string.is_match "^https?://[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}(:[1-9][0-9]{0,4})?(/[A-Za-z0-9._/-]*)?$" v) then
    false
  else
    let scheme_len = if std.string.is_match "^https://" v then 8 else 7 in
    let rest = std.string.substring scheme_len (std.string.length v) v in
    let authority = std.array.first (std.string.split "/" rest) in
    let parts = std.string.split ":" authority in
    let host = std.array.first parts in
    let port_ok =
      if std.array.length parts == 2 then
        fleet.extract_port authority > 0
      else
        std.array.length parts == 1
    in
    port_ok && (host == "127.0.0.1" || fleet.is_direct_lan_ipv4 host)
in

let _validate_seeded_lazy_store_roots = fun v =>
  if !(std.is_record v) then
    'Error { message = "SeededLazyStoreRoots violation: expected record with non-empty store_paths and substituters arrays" }
  else if !(std.record.has_field "store_paths" v) || !(std.is_array v.store_paths) then
    'Error { message = "SeededLazyStoreRoots violation: missing or non-array store_paths field" }
  else if std.array.length v.store_paths == 0 then
    'Error { message = "SeededLazyStoreRoots violation: store_paths must be non-empty" }
  else if !(std.array.all _is_valid_lazy_store_path v.store_paths) then
    'Error { message = "SeededLazyStoreRoots violation: every store_paths entry must start with /mantle/store/ or /nix/store/ without '..'" }
  else if !(std.record.has_field "substituters" v) || !(std.is_array v.substituters) then
    'Error { message = "SeededLazyStoreRoots violation: missing or non-array substituters field" }
  else if std.array.length v.substituters == 0 then
    'Error { message = "SeededLazyStoreRoots violation: substituters must be non-empty" }
  else if !(std.array.all _is_valid_substituter_url v.substituters) then
    'Error { message = "SeededLazyStoreRoots violation: every substituters entry must be a valid local http(s)://127.0.0.1:... or RFC1918 LAN URL" }
  else
    'Ok
in

let _is_seeded_lazy_store_roots = fun v =>
  _validate_seeded_lazy_store_roots v == 'Ok
in

let _is_safe_model_source_path = fun v =>
  disk_headroom.is_safe_absolute_path v
  && disk_headroom.parent_dir v != "/"
  && !(credentials.is_forbidden_secret_path v)
  && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
  && !(std.string.contains ".." v)
in

let _validate_ca_model_asset = fun v =>
  if !(std.is_record v) then
    'Error { message = "CaModelAsset violation: expected record { name, source_path, chunk_bytes, root_name }" }
  else if !(std.record.has_field "name" v) || !(_is_valid_root_name v.name) then
    'Error { message = "CaModelAsset violation: name must be a non-empty safe identifier matching ^[A-Za-z0-9][A-Za-z0-9._-]*$" }
  else if !(std.record.has_field "source_path" v) || !(_is_safe_model_source_path v.source_path) then
    'Error { message = "CaModelAsset violation: source_path must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'" }
  else if !(std.record.has_field "chunk_bytes" v)
  || !(std.is_number v.chunk_bytes)
  || !(std.number.is_integer v.chunk_bytes)
  || v.chunk_bytes < _min_model_chunk_bytes
  || v.chunk_bytes > _max_model_chunk_bytes then
    'Error {
      message = "CaModelAsset violation: chunk_bytes must be an integer in %{std.to_string _min_model_chunk_bytes}..=%{std.to_string _max_model_chunk_bytes}",
    }
  else if !(std.record.has_field "root_name" v) || !(std.is_string v.root_name) || v.root_name != _model_assets_root_name then
    'Error { message = "CaModelAsset violation: root_name must equal '%{_model_assets_root_name}'" }
  else
    'Ok
in

let _is_ca_model_asset = fun v =>
  _validate_ca_model_asset v == 'Ok
in

let _validate_ca_model_assets = fun v =>
  if !(std.is_array v) then
    'Error { message = "CaModelAssets violation: expected an Array of CaModelAsset records" }
  else
    let errors =
      v
      |> std.array.flat_map (fun item =>
        _validate_ca_model_asset item
        |> match {
          'Ok => [],
          'Error e => [e.message],
        }
      )
    in
    if std.array.length errors > 0 then
      'Error { message = std.array.first errors }
    else if _has_duplicates (v |> std.array.map (fun item => item.name)) then
      'Error { message = "CaModelAssets violation: model asset names must be unique" }
    else
      'Ok
in

let _is_ca_model_assets = fun v =>
  _validate_ca_model_assets v == 'Ok
in

let _collect_unit_strings = fun unit_name unit =>
  let text_entries =
    if std.is_record unit && std.record.has_field "text" unit && std.is_string unit.text then
      [{ loc = "unit %{unit_name}.text", value = unit.text }]
    else
      []
  in
  let section_entries =
    if std.is_record unit && std.record.has_field "sections" unit && std.is_record unit.sections then
      unit.sections
      |> std.record.fields
      |> std.array.flat_map (fun sec_name =>
        let sec = std.record.get sec_name unit.sections in
        if std.is_record sec then
          sec
          |> std.record.fields
          |> std.array.flat_map (fun key =>
            let val = std.record.get key sec in
            if std.is_string val then
              [{ loc = "unit %{unit_name} [%{sec_name}].%{key}", value = val }]
            else if std.is_array val then
              val
              |> std.array.filter std.is_string
              |> std.array.map (fun elem => { loc = "unit %{unit_name} [%{sec_name}].%{key}", value = elem })
            else
              []
          )
        else
          []
      )
    else
      []
  in
  text_entries @ section_entries
in

let _collect_host_state_strings = fun out =>
  let host =
    if std.is_record out && std.record.has_field "host" out && std.is_record out.host then
      out.host
    else
      out
  in
  if !(std.is_record host) then
    []
  else
    let unit_strings =
      if std.record.has_field "units" host && std.is_record host.units then
        host.units
        |> std.record.fields
        |> std.array.flat_map (fun uname => _collect_unit_strings uname (std.record.get uname host.units))
      else
        []
    in
    let tmpfile_strings =
      if std.record.has_field "tmpfiles" host && std.is_array host.tmpfiles then
        host.tmpfiles
        |> std.array.filter std.is_string
        |> std.array.map (fun line => { loc = "tmpfiles", value = line })
      else
        []
    in
    let env_strings =
      if std.record.has_field "environment" host && std.is_record host.environment then
        host.environment
        |> std.record.fields
        |> std.array.flat_map (fun k =>
          let val = std.record.get k host.environment in
          if std.is_string val then
            [{ loc = "environment.%{k}", value = val }]
          else
            []
        )
      else
        []
    in
    unit_strings @ tmpfile_strings @ env_strings
in

let _validate_no_split_mantle_state_dirs = fun target =>
  let outputs =
    if std.is_array target then
      target
    else if std.is_record target then
      [target]
    else
      []
  in
  if !(std.is_array target || std.is_record target) then
    'Error { message = "NoSplitMantleStateDirs violation: expected host output record or Array of host outputs" }
  else
    let scanned = outputs |> std.array.flat_map _collect_host_state_strings in
    let violations =
      scanned
      |> std.array.flat_map (fun entry =>
        _forbidden_split_state_dirs
        |> std.array.filter (fun forbidden => std.string.contains forbidden entry.value)
        |> std.array.map (fun forbidden => "%{entry.loc} references forbidden split state dir '%{forbidden}'")
      )
    in
    if std.array.length violations > 0 then
      'Error {
        message = "NoSplitMantleStateDirs violation: %{std.string.join "; " violations}",
      }
    else
      'Ok
in

let _is_no_split_mantle_state_dirs = fun target =>
  _validate_no_split_mantle_state_dirs target == 'Ok
in

let _assert_no_split_mantle_state_dirs = fun target =>
  _validate_no_split_mantle_state_dirs target
  |> match {
    'Ok => true,
    'Error e => std.fail_with e.message,
  }
in

let _extract_lazy_store_service = fun target =>
  if !(std.is_record target) then
    'Error { message = "HostVisibleFuseMount violation: expected Service section, unit, or host output record" }
  else if std.record.has_field "host" target && std.is_record target.host then
    if std.record.has_field "units" target.host
    && std.is_record target.host.units
    && std.record.has_field "mantle-lazy-store.service" target.host.units then
      let u = target.host.units."mantle-lazy-store.service" in
      if std.is_record u && std.record.has_field "sections" u && std.is_record u.sections && std.record.has_field "Service" u.sections && std.is_record u.sections.Service then
        'Ok u.sections.Service
      else
        'Error { message = "HostVisibleFuseMount violation: mantle-lazy-store.service is missing sections.Service" }
    else
      'Error { message = "HostVisibleFuseMount violation: host output is missing units.\"mantle-lazy-store.service\"" }
  else if std.record.has_field "units" target && std.is_record target.units then
    if std.record.has_field "mantle-lazy-store.service" target.units then
      let u = target.units."mantle-lazy-store.service" in
      if std.is_record u && std.record.has_field "sections" u && std.is_record u.sections && std.record.has_field "Service" u.sections && std.is_record u.sections.Service then
        'Ok u.sections.Service
      else
        'Error { message = "HostVisibleFuseMount violation: mantle-lazy-store.service is missing sections.Service" }
    else
      'Error { message = "HostVisibleFuseMount violation: host record is missing units.\"mantle-lazy-store.service\"" }
  else if std.record.has_field "sections" target && std.is_record target.sections then
    if std.record.has_field "Service" target.sections && std.is_record target.sections.Service then
      'Ok target.sections.Service
    else
      'Error { message = "HostVisibleFuseMount violation: unit record is missing sections.Service" }
  else
    'Ok target
in

let _validate_host_visible_fuse_mount = fun target =>
  _extract_lazy_store_service target
  |> match {
    'Error e => 'Error e,
    'Ok svc =>
      if !(std.record.has_field "MountFlags" svc) || !(std.is_string svc.MountFlags) || svc.MountFlags != "shared" then
        'Error {
          message = "HostVisibleFuseMount violation: mantle-lazy-store.service [Service] must set MountFlags = \"shared\" so FUSE3 mounts propagate to host /proc/mounts (got %{if std.record.has_field "MountFlags" svc then "'%{std.to_string svc.MountFlags}'" else "missing"})",
        }
      else
        let forbidden_present =
          _mount_ns_isolating_directives
          |> std.array.filter (fun directive => std.record.has_field directive svc)
        in
        if std.array.length forbidden_present > 0 then
          'Error {
            message = "HostVisibleFuseMount violation: mantle-lazy-store.service [Service] must not set mount-namespace-isolating directive(s): %{std.string.join ", " forbidden_present}",
          }
        else
          'Ok,
  }
in

let _is_host_visible_fuse_mount = fun target =>
  _validate_host_visible_fuse_mount target == 'Ok
in

let _assert_host_visible_fuse_mount = fun target =>
  _validate_host_visible_fuse_mount target
  |> match {
    'Ok => true,
    'Error e => std.fail_with e.message,
  }
in

let _unwrap_host = fun out =>
  if std.is_record out && std.record.has_field "host" out && std.is_record out.host then
    out.host
  else
    out
in

let _validate_mantle_store_exec_preference = fun target =>
  if !(std.is_record target) then
    'Error { message = "MantleStoreExecPreference violation: expected record { ca_host, mf_host }" }
  else
    let ca_raw =
      if std.record.has_field "ca_host" target then
        target.ca_host
      else if std.record.has_field "ca_out" target then
        target.ca_out
      else
        null
    in
    let mf_raw =
      if std.record.has_field "mf_host" target then
        target.mf_host
      else if std.record.has_field "mf_out" target then
        target.mf_out
      else
        null
    in
    let ca_host = _unwrap_host ca_raw in
    let mf_host = _unwrap_host mf_raw in
    if !(std.is_record ca_host) || !(std.record.has_field "files" ca_host) || !(std.is_record ca_host.files) then
      'Error { message = "MantleStoreExecPreference violation: mantle-ca-plane host output missing files record" }
    else if !(std.record.has_field "mantle-ca/exec-mantle.nu" ca_host.files) then
      'Error { message = "MantleStoreExecPreference violation: mantle-ca-plane must emit %{_exec_mantle_wrapper_path} (files.\"mantle-ca/exec-mantle.nu\")" }
    else
      let exec_file = ca_host.files."mantle-ca/exec-mantle.nu" in
      if !(std.is_record exec_file)
      || !(std.record.has_field "mode" exec_file)
      || exec_file.mode != "0755"
      || !(std.record.has_field "text" exec_file)
      || !(std.is_string exec_file.text)
      || !(std.string.contains "/mantle/store/" exec_file.text)
      || !(std.string.contains "exec " exec_file.text) then
        'Error { message = "MantleStoreExecPreference violation: %{_exec_mantle_wrapper_path} must be mode 0755 pure Nushell that execs from /mantle/store/" }
      else if !(std.is_record mf_host) || !(std.record.has_field "units" mf_host) || !(std.is_record mf_host.units) then
        'Error { message = "MantleStoreExecPreference violation: mantle-fleet host output missing units record" }
      else if !(std.record.has_field "mantle-cas-http.service" mf_host.units)
      || !(std.is_string mf_host.units."mantle-cas-http.service".sections.Service.ExecStart)
      || !(std.string.contains _exec_mantle_wrapper_path mf_host.units."mantle-cas-http.service".sections.Service.ExecStart) then
        'Error {
          message = "MantleStoreExecPreference violation: mantle-cas-http.service ExecStart must invoke %{_exec_mantle_wrapper_path} to prefer /mantle/store execution",
        }
      else if !(std.record.has_field "mantle-rust-cache.service" mf_host.units)
      || !(std.is_string mf_host.units."mantle-rust-cache.service".sections.Service.ExecStart)
      || !(std.string.contains _exec_mantle_wrapper_path mf_host.units."mantle-rust-cache.service".sections.Service.ExecStart) then
        'Error {
          message = "MantleStoreExecPreference violation: mantle-rust-cache.service ExecStart must invoke %{_exec_mantle_wrapper_path} to prefer /mantle/store execution",
        }
      else
        'Ok
in

let _is_mantle_store_exec_preference = fun target =>
  _validate_mantle_store_exec_preference target == 'Ok
in

let _assert_mantle_store_exec_preference = fun target =>
  _validate_mantle_store_exec_preference target
  |> match {
    'Ok => true,
    'Error e => std.fail_with e.message,
  }
in

let _validate_legacy_silo_budget = fun host_name active_legacy =>
  if !(std.is_string host_name) || !(std.record.has_field host_name _legacy_silo_budgets) then
    'Error {
      message = "LegacySiloBudget violation: unknown fleet host '%{std.to_string host_name}'",
    }
  else if !(std.is_array active_legacy) || !(std.array.all std.is_string active_legacy) then
    'Error {
      message = "LegacySiloBudget violation on '%{host_name}': expected Array String of legacy stateful service names",
    }
  else
    let budget = std.record.get host_name _legacy_silo_budgets in
    let unique_active = _dedup_sorted active_legacy in
    let disallowed =
      unique_active
      |> std.array.filter (fun svc => !(std.array.elem svc budget.allowed))
    in
    if std.array.length disallowed > 0 then
      'Error {
        message = "LegacySiloBudget violation on '%{host_name}': disallowed legacy stateful service(s) [%{std.string.join ", " disallowed}] (allowed: [%{std.string.join ", " budget.allowed}], max=%{std.to_string budget.max})",
      }
    else if std.array.length unique_active > budget.max then
      'Error {
        message = "LegacySiloBudget violation on '%{host_name}': legacy stateful silo count %{std.to_string (std.array.length unique_active)} exceeds ceiling %{std.to_string budget.max}",
      }
    else
      'Ok
in

let _MantleStorePrefix =
  std.contract.custom (fun label value =>
    _validate_mantle_store_prefix value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _UnifiedMantleStateDir =
  std.contract.custom (fun label value =>
    _validate_unified_mantle_state_dir value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _BoundedPeerTimeoutMs =
  std.contract.custom (fun label value =>
    _validate_bounded_peer_timeout_ms value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _CanonicalReplicatedRoots =
  std.contract.custom (fun label value =>
    _validate_canonical_replicated_roots value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _HyperstoreQuorumCount =
  std.contract.custom (fun label value =>
    _validate_hyperstore_quorum_count value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _SafeUcanPath =
  std.contract.custom (fun label value =>
    _validate_ucan_path "ucan_path" value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _LazyMountDir =
  std.contract.custom (fun label value =>
    _validate_lazy_mount_dir value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _SeededLazyStoreRoots =
  std.contract.custom (fun label value =>
    _validate_seeded_lazy_store_roots value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _CaModelAsset =
  std.contract.custom (fun label value =>
    _validate_ca_model_asset value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _CaModelAssets =
  std.contract.custom (fun label value =>
    _validate_ca_model_assets value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _NoSplitMantleStateDirs =
  std.contract.custom (fun label value =>
    _validate_no_split_mantle_state_dirs value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _HostVisibleFuseMount =
  std.contract.custom (fun label value =>
    _validate_host_visible_fuse_mount value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _MantleStoreExecPreference =
  std.contract.custom (fun label value =>
    _validate_mantle_store_exec_preference value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _LegacySiloBudget = fun host_name =>
  std.contract.custom (fun label value =>
    _validate_legacy_silo_budget host_name value
    |> match {
      'Ok => 'Ok value,
      'Error e => label |> std.contract.label.with_message e.message |> std.contract.blame,
    }
  )
in

let _placement_matches_machine = fun machine_name machine_tags placement =>
  let by_machines =
    if !(std.record.has_field "machines" placement) then
      false
    else if std.is_array placement.machines then
      std.array.elem machine_name placement.machines
    else if std.is_record placement.machines then
      std.record.has_field machine_name placement.machines
    else
      false
  in
  let by_tags =
    if std.record.has_field "tags" placement && std.is_array placement.tags then
      placement.tags |> std.array.any (fun tag => std.array.elem tag machine_tags)
    else
      false
  in
  by_machines || by_tags
in

let _active_legacy_silos_for_host = fun host_name inv =>
  let machine = std.record.get host_name inv.machines in
  let machine_tags = if std.record.has_field "tags" machine then machine.tags else [] in
  inv.instances
  |> std.record.values
  |> std.array.filter (fun inst_def =>
    std.array.elem inst_def.service _legacy_stateful_services
    && (
      inst_def.roles
      |> std.record.values
      |> std.array.any (fun placement => _placement_matches_machine host_name machine_tags placement)
    )
  )
  |> std.array.map (fun inst_def => inst_def.service)
  |> _dedup_sorted
in

let _assert_true = fun host_name invariant cond =>
  if cond then
    true
  else
    std.fail_with "ca-store-contracts [%{host_name}]: invariant failed: %{invariant}"
in

let _assert_host_ca_plane_converged = fun host_name inv eval_fn =>
  let required_services = [
    "mantle-fleet",
    "mantle-ca-plane",
    "mantle-ratchet-scheduler",
    "aspen-vault",
    "onix-creds-agent",
    "mantle-daemon",
  ]
  in
  let _check_machine =
    _assert_true host_name "machine declared as OnixOS systemd_host" (
      std.record.has_field host_name inv.machines
      && (std.record.get host_name inv.machines).class == 'onixos
      && (std.record.get host_name inv.machines).onixos.runtime == 'systemd_host
    )
  in
  let _check_required_instances =
    required_services
    |> std.array.all (fun svc =>
      _assert_true host_name "inventory wires required CA-plane service '%{svc}' with JSON-serializable settings" (
        std.record.has_field svc inv.instances
        && std.record.has_field "host" (std.record.get svc inv.instances).roles
        && std.is_string (
          std.serialize 'Json (
            if std.record.has_field "settings" (std.record.get svc inv.instances).roles.host then
              (std.record.get svc inv.instances).roles.host.settings
            else
              {}
          )
        )
      )
    )
  in
  let mf_settings =
    if std.record.has_field "settings" inv.instances."mantle-fleet".roles.host then
      inv.instances."mantle-fleet".roles.host.settings
    else
      {}
  in
  let mf_out = eval_fn "mantle-fleet" "host" in
  let ca_out = eval_fn "mantle-ca-plane" "host" in
  let ratchet_out = eval_fn "mantle-ratchet-scheduler" "host" in
  let vault_out = eval_fn "aspen-vault" "host" in
  let creds_out = eval_fn "onix-creds-agent" "host" in
  let daemon_out = eval_fn "mantle-daemon" "host" in
  let all_outs = [mf_out, ca_out, ratchet_out, vault_out, creds_out, daemon_out] in

  let mf_host = mf_out.host in
  let ca_host = ca_out.host in
  let ratchet_host = ratchet_out.host in

  let ca_manifest = std.deserialize 'Json ca_host.files."mantle-ca/ca-plane.json".text in
  let ucan_policy = std.deserialize 'Json ca_host.files."mantle-ca/ucan-policy.json".text in
  let lazy_roots_doc = std.deserialize 'Json ca_host.files."mantle-ca/lazy-store-roots.json".text in
  let sync_script = ca_host.files."mantle-ca/run-ca-sync.nu".text in
  let mint_script = ca_host.files."mantle-ca/mint-ucan-token.nu".text in
  let lazy_script = ca_host.files."mantle-ca/launch-lazy-store.nu".text in
  let ratchet_script = ratchet_host.files."mantle-ratchet/run-scheduler-tick.nu".text in
  let env_d_conf = mf_host.files."systemd/environment.d/50-mantle-ca-plane.conf".text in
  let hyperstore_env_nu = mf_host.files."mantle-ca/hyperstore-env.nu".text in
  let cas_svc = mf_host.units."mantle-cas-http.service".sections.Service in
  let rust_cache_svc = mf_host.units."mantle-rust-cache.service".sections.Service in
  let lazy_unit = ca_host.units."mantle-lazy-store.service".sections.Unit in
  let ratchet_svc = ratchet_host.units."mantle-ratchet-scheduler.service".sections.Service in
  let expected_timeout_str = std.to_string ca_manifest.peer_timeout_ms in

  # Compile-time contract applications on evaluated manifest & unit outputs
  let _prefix_ok = ca_manifest.store_prefix | _MantleStorePrefix in
  let _store_dir_ok = ca_manifest.mantle_store_dir | _MantleStorePrefix in
  let _state_dir_ok = ca_manifest.unified_state_dir | _UnifiedMantleStateDir in
  let _overlay_state_ok = ca_manifest.layer1_store_overlay.state_dir | _UnifiedMantleStateDir in
  let _roots_ok = ca_manifest.replicated_roots | _CanonicalReplicatedRoots in
  let _quorum_ok = ca_manifest.hyperstore_quorum | _HyperstoreQuorumCount in
  let _peer_timeout_ok = ca_manifest.peer_timeout_ms | _BoundedPeerTimeoutMs in
  let _lazy_roots_file_ok = lazy_roots_doc | _SeededLazyStoreRoots in
  let _lazy_roots_manifest_ok = ca_manifest.lazy_store_roots | _SeededLazyStoreRoots in
  let _model_assets_ok = ca_manifest.ca_model_assets | _CaModelAssets in
  let _no_split_ok = [mf_out, ca_out] | _NoSplitMantleStateDirs in
  let _fuse_mount_ok = ca_out | _HostVisibleFuseMount in
  let _exec_pref_target = { ca_host = ca_out.host, mf_host = mf_out.host } in
  let _exec_pref_ok = _exec_pref_target | _MantleStoreExecPreference in
  let active_legacy = _active_legacy_silos_for_host host_name inv in
  let _legacy_budget_ok = active_legacy | _LegacySiloBudget host_name in

  let checks = [
    _check_machine,
    _check_required_instances,
    # Item 1: /mantle/store prefix + FUSE3 lazy-store unit + host-visible MountFlags=shared + seeded lazy-store-roots.json + /mantle/store exec preference
    _assert_true host_name "mantle-fleet exports /mantle/store prefix" (
      mf_host.environment.KILN_MANTLE_STORE_PREFIX == _canonical_store_prefix
    ),
    _assert_true host_name "mantle-ca-plane provisions /mantle/store tmpfile" (
      std.array.elem "d /mantle/store 0755 root root -" ca_host.tmpfiles
    ),
    _assert_true host_name "mantle-ca-plane emits FUSE3 mantle-lazy-store.service with seeded lazy-store-roots.json" (
      std.record.has_field "mantle-lazy-store.service" ca_host.units
      && std.record.has_field "mantle-ca/lazy-store-roots.json" ca_host.files
      && lazy_unit.ConditionPathExists == "/dev/fuse"
      && std.array.elem "mantle-cas-http.service" lazy_unit.After
      && std.string.contains "lazy-mount" lazy_script
      && std.string.contains "/etc/mantle-ca/lazy-store-roots.json" lazy_script
    ),
    _assert_true host_name "mantle-lazy-store.service enforces host-visible FUSE3 mount (MountFlags=shared, zero mount-namespace isolation)" (
      _assert_host_visible_fuse_mount ca_out
    ),
    _assert_true host_name "mantle-ca-plane emits /etc/mantle-ca/exec-mantle.nu and mantle-cas-http/mantle-rust-cache prefer /mantle/store execution" (
      _assert_mantle_store_exec_preference _exec_pref_target
    ),
    _assert_true host_name "/var/lib/kiln-mantle/state tmpfiles entry uses 0755 (not 0750) across mantle-fleet and mantle-ca-plane" (
      (mf_host.tmpfiles |> std.array.any (fun l => std.string.is_match "^d /var/lib/kiln-mantle/state 0755 " l))
      && !(mf_host.tmpfiles |> std.array.any (fun l => std.string.is_match "^d /var/lib/kiln-mantle/state 0750 " l))
      && (ca_host.tmpfiles |> std.array.any (fun l => std.string.is_match "^d /var/lib/kiln-mantle/state 0755 " l))
      && !(ca_host.tmpfiles |> std.array.any (fun l => std.string.is_match "^d /var/lib/kiln-mantle/state 0750 " l))
    ),
    # Item 2: Unified /var/lib/kiln-mantle/state + zero legacy split state dirs + dedicated /mantle/store rust-cache-index + bounded peer timeout + Hyperstore env
    _assert_true host_name "zero split Mantle state directories across mantle-fleet and mantle-ca-plane" (
      _assert_no_split_mantle_state_dirs [mf_out, ca_out]
      && std.string.contains "--state-dir /var/lib/kiln-mantle/rust-cache-index" rust_cache_svc.ExecStart
    ),
    _assert_true host_name "mantle-fleet unifies state dir and bounded peer timeout in environment & 50-mantle-ca-plane.conf" (
      mf_host.environment.ONIX_MANTLE_STATE_DIR == _canonical_state_dir
      && mf_host.environment.KILN_MANTLE_STATE == _canonical_state_dir
      && mf_host.environment.CRUNCH_STATE_DIR == _canonical_state_dir
      && std.string.contains "ONIX_MANTLE_STATE_DIR=/var/lib/kiln-mantle/state" env_d_conf
      && std.string.contains "KILN_MANTLE_STATE=/var/lib/kiln-mantle/state" env_d_conf
      && std.string.contains "CRUNCH_STATE_DIR=/var/lib/kiln-mantle/state" env_d_conf
      && std.string.contains "MANTLE_CAS_PEER_TIMEOUT_MS=%{expected_timeout_str}" env_d_conf
      && std.string.contains "MANTLE_HYPERSTORE_CAS_URL=http://127.0.0.1:7780" env_d_conf
      && std.string.contains "MANTLE_HYPERSTORE_QUORUM=2" env_d_conf
      && std.string.contains "MANTLE_EVAL_CACHE_CAS_URL=http://127.0.0.1:7780" env_d_conf
      && std.string.contains "ONIX_LOWERING_CACHE_DIR=/var/lib/kiln-mantle/hyperstore/onix-lowering" env_d_conf
      && std.string.contains "VERUS_Z3_HYPERSTORE_DOMAIN=verus-z3" env_d_conf
      && std.string.contains "MANTLE_CAS_UCAN_TOKEN_FILE=/run/mantle-ca/cas-put.ucan" env_d_conf
      && std.string.contains "MANTLE_HYPERSTORE_QUORUM" hyperstore_env_nu
      && std.string.contains "MANTLE_CAS_PEER_TIMEOUT_MS" hyperstore_env_nu
    ),
    _assert_true host_name "mantle-cas-http.service uses unified state dir and bounded peer timeout" (
      std.array.elem "ONIX_MANTLE_STATE_DIR=/var/lib/kiln-mantle/state" cas_svc.Environment
      && std.array.elem "KILN_MANTLE_STATE=/var/lib/kiln-mantle/state" cas_svc.Environment
      && std.array.elem "MANTLE_CAS_PEER_TIMEOUT_MS=%{expected_timeout_str}" cas_svc.Environment
    ),
    # Item 3: CA-tree workflow resolution on mantle-ratchet-scheduler
    _assert_true host_name "mantle-ratchet-scheduler resolves CA tree roots before git fallback with UCAN token" (
      std.array.elem "MANTLE_CAS_UCAN_TOKEN_FILE=/run/mantle-ca/cas-put.ucan" ratchet_svc.Environment
      && std.string.contains "tree-main-kiln" ratchet_script
      && std.string.contains "root get --name" ratchet_script
      && std.string.contains "tree materialize" ratchet_script
      && std.string.contains "source_mode" ratchet_script
      && std.string.contains "ca-tree" ratchet_script
      && std.string.contains "kiln_tree_uri" ratchet_script
    ),
    # Item 4: UCAN enforcement on mantle-fleet + UCAN minting timer + Merkle receipts
    _assert_true host_name "mantle-fleet enforces ucan_enforce == true, UCAN verifying key, and ExecStartPre keygen on mantle-cas-http.service" (
      (!(std.record.has_field "ucan_enforce" mf_settings) || mf_settings.ucan_enforce == true)
      && std.record.has_field "ExecStartPre" cas_svc
      && (cas_svc.Environment |> std.array.any (fun e => std.string.is_match "^MANTLE_CAS_UCAN_VERIFYING_KEY_FILE=/" e))
    ),
    _assert_true host_name "mantle-ca-plane wires mantle-ca-ucan-mint.{service,timer} and Merkle receipts" (
      std.record.has_field "mantle-ca-ucan-mint.service" ca_host.units
      && std.record.has_field "mantle-ca-ucan-mint.timer" ca_host.units
      && std.string.contains "ucan mint" mint_script
      && std.string.contains "receipt append --kind sync" sync_script
      && std.string.contains "receipt append --kind ratchet" ratchet_script
    ),
    # Item 5: All 7 canonical replicated roots + blob unification + bounded peer timeout in sync runner
    _assert_true host_name "mantle-ca-plane run-ca-sync.nu replicates all 7 canonical control-plane roots and runs unify-blobs" (
      (_canonical_replicated_roots |> std.array.all (fun root_name => std.string.contains root_name sync_script))
      && std.string.contains "unify-blobs" sync_script
      && std.string.contains "MANTLE_CAS_PEER_TIMEOUT_MS" sync_script
    ),
    # Item 6: Zero Clan vars across all CA-plane services + UCAN policy
    _assert_true host_name "zero Clan vars across all 6 CA-plane services" (
      all_outs |> std.array.all credentials.assert_zero_clan_vars
    ),
    _assert_true host_name "ucan-policy.json enforces Ed25519 and forbids Clan vars" (
      ucan_policy.require_ed25519 == true
      && ucan_policy.forbid_clan_vars == true
      && ucan_policy.max_ttl_secs == 3600
      && ca_manifest.layer6_zero_clan_vars == true
      && ca_manifest.layer6_creds_socket == "/run/onix-creds/socket"
    ),
    # Item 7: app-state-root + model-assets-root support + LegacySiloBudget verified above
    _assert_true host_name "mantle-ca-plane supports app-state-root and model-assets-root indexing" (
      std.string.contains "app-state-root" sync_script
      && std.string.contains "app_state_root" sync_script
      && std.string.contains "model-assets-root" sync_script
      && std.string.contains "model_assets_root" sync_script
    ),
  ]
  in
  std.seq _prefix_ok (
    std.seq _store_dir_ok (
      std.seq _state_dir_ok (
        std.seq _overlay_state_ok (
          std.seq _roots_ok (
            std.seq _quorum_ok (
              std.seq _peer_timeout_ok (
                std.seq _lazy_roots_file_ok (
                  std.seq _lazy_roots_manifest_ok (
                    std.seq _model_assets_ok (
                      std.seq _no_split_ok (
                        std.seq _fuse_mount_ok (
                          std.seq _exec_pref_ok (
                            std.seq _legacy_budget_ok (
                              std.array.all (fun ok => ok) checks
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
          )
        )
      )
    )
  )
in

{
  # Canonical constants
  canonical_store_prefix = _canonical_store_prefix,
  canonical_state_dir = _canonical_state_dir,
  exec_mantle_wrapper_path = _exec_mantle_wrapper_path,
  mount_ns_isolating_directives = _mount_ns_isolating_directives,
  canonical_replicated_roots = _canonical_replicated_roots,
  forbidden_split_state_dirs = _forbidden_split_state_dirs,
  min_hyperstore_quorum = _min_hyperstore_quorum,
  min_peer_timeout_ms = _min_peer_timeout_ms,
  max_peer_timeout_ms = _max_peer_timeout_ms,
  default_peer_timeout_ms = _default_peer_timeout_ms,
  min_model_chunk_bytes = _min_model_chunk_bytes,
  max_model_chunk_bytes = _max_model_chunk_bytes,
  model_assets_root_name = _model_assets_root_name,
  legacy_stateful_services = _legacy_stateful_services,
  legacy_silo_budgets = _legacy_silo_budgets,

  # Predicates & validators
  is_mantle_store_prefix = _is_mantle_store_prefix,
  validate_mantle_store_prefix = _validate_mantle_store_prefix,
  is_unified_mantle_state_dir = _is_unified_mantle_state_dir,
  validate_unified_mantle_state_dir = _validate_unified_mantle_state_dir,
  is_bounded_peer_timeout_ms = _is_bounded_peer_timeout_ms,
  validate_bounded_peer_timeout_ms = _validate_bounded_peer_timeout_ms,
  is_valid_root_name = _is_valid_root_name,
  is_canonical_replicated_roots = _is_canonical_replicated_roots,
  validate_canonical_replicated_roots = _validate_canonical_replicated_roots,
  is_hyperstore_quorum_count = _is_hyperstore_quorum_count,
  validate_hyperstore_quorum_count = _validate_hyperstore_quorum_count,
  is_safe_ucan_path = _is_safe_ucan_path,
  validate_ucan_path = _validate_ucan_path,
  is_safe_lazy_mount_dir = _is_safe_lazy_mount_dir,
  validate_lazy_mount_dir = _validate_lazy_mount_dir,
  is_valid_lazy_store_path = _is_valid_lazy_store_path,
  is_valid_substituter_url = _is_valid_substituter_url,
  is_seeded_lazy_store_roots = _is_seeded_lazy_store_roots,
  validate_seeded_lazy_store_roots = _validate_seeded_lazy_store_roots,
  is_safe_model_source_path = _is_safe_model_source_path,
  is_ca_model_asset = _is_ca_model_asset,
  validate_ca_model_asset = _validate_ca_model_asset,
  is_ca_model_assets = _is_ca_model_assets,
  validate_ca_model_assets = _validate_ca_model_assets,
  is_no_split_mantle_state_dirs = _is_no_split_mantle_state_dirs,
  validate_no_split_mantle_state_dirs = _validate_no_split_mantle_state_dirs,
  assert_no_split_mantle_state_dirs = _assert_no_split_mantle_state_dirs,
  is_host_visible_fuse_mount = _is_host_visible_fuse_mount,
  validate_host_visible_fuse_mount = _validate_host_visible_fuse_mount,
  assert_host_visible_fuse_mount = _assert_host_visible_fuse_mount,
  is_mantle_store_exec_preference = _is_mantle_store_exec_preference,
  validate_mantle_store_exec_preference = _validate_mantle_store_exec_preference,
  assert_mantle_store_exec_preference = _assert_mantle_store_exec_preference,
  validate_legacy_silo_budget = _validate_legacy_silo_budget,

  # Compile-time Nickel contracts
  MantleStorePrefix = _MantleStorePrefix,
  UnifiedMantleStateDir = _UnifiedMantleStateDir,
  BoundedPeerTimeoutMs = _BoundedPeerTimeoutMs,
  CanonicalReplicatedRoots = _CanonicalReplicatedRoots,
  HyperstoreQuorumCount = _HyperstoreQuorumCount,
  SafeUcanPath = _SafeUcanPath,
  LazyMountDir = _LazyMountDir,
  SeededLazyStoreRoots = _SeededLazyStoreRoots,
  CaModelAsset = _CaModelAsset,
  CaModelAssets = _CaModelAssets,
  NoSplitMantleStateDirs = _NoSplitMantleStateDirs,
  HostVisibleFuseMount = _HostVisibleFuseMount,
  MantleStoreExecPreference = _MantleStoreExecPreference,
  LegacySiloBudget = _LegacySiloBudget,

  # Inventory inspection & fleet convergence assertion
  active_legacy_silos_for_host = _active_legacy_silos_for_host,
  assert_host_ca_plane_converged = _assert_host_ca_plane_converged,
}
