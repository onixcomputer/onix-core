# Compile-time Nickel contracts enforcing ALL 8 Distributed CA Store Plane
# invariants across all 5 fleet hosts (`aspen1`, `aspen2`, `aspen3`,
# `britton-mac-pro`, `britton-desktop`) at Nickel evaluation time:
#
#   1. Canonical `/mantle/store` prefix (`MantleStorePrefix`) + FUSE3 lazy-store unit
#   2. Unified host state directory `/var/lib/kiln-mantle/state` (`UnifiedMantleStateDir`)
#      + Hyperstore quorum >= 2 (`HyperstoreQuorumCount`) + unified systemd/Nu env
#   3. CA-tree (`tree://<blake3>`) workflow & source resolution (`mantle-ratchet-scheduler`)
#   4. Ed25519 UCAN capability enforcement on `mantle-cas-http.service` + Merkle receipt chain
#   5. All 5 canonical replicated control-plane CA roots (`CanonicalReplicatedRoots`)
#   6. Zero Clan `vars/` + `onix-creds-agent` AF_UNIX socket + Aspen Vault + UCAN policy
#   7. Per-host compile-time `LegacySiloBudget` allowlist & zero-headroom cap + `app-state-root`
#   8. All-5 fleet convergence & strict JSON-serializability
let credentials = import "credentials.ncl" in
let disk_headroom = import "disk-headroom.ncl" in

let _canonical_store_prefix : String = "/mantle/store" in
let _canonical_state_dir : String = "/var/lib/kiln-mantle/state" in
let _min_hyperstore_quorum : Number = 2 in
let _canonical_replicated_roots : Array String = [
  "receipt-chain-head",
  "lattice-store-root",
  "pathinfo-root",
  "tree-main-kiln",
  "tree-main-onix-core",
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
  let sync_script = ca_host.files."mantle-ca/run-ca-sync.nu".text in
  let mint_script = ca_host.files."mantle-ca/mint-ucan-token.nu".text in
  let lazy_script = ca_host.files."mantle-ca/launch-lazy-store.nu".text in
  let ratchet_script = ratchet_host.files."mantle-ratchet/run-scheduler-tick.nu".text in
  let env_d_conf = mf_host.files."systemd/environment.d/50-mantle-ca-plane.conf".text in
  let hyperstore_env_nu = mf_host.files."mantle-ca/hyperstore-env.nu".text in
  let cas_svc = mf_host.units."mantle-cas-http.service".sections.Service in
  let lazy_unit = ca_host.units."mantle-lazy-store.service".sections.Unit in
  let ratchet_svc = ratchet_host.units."mantle-ratchet-scheduler.service".sections.Service in

  # Compile-time contract applications on evaluated manifest values
  let _prefix_ok = ca_manifest.store_prefix | _MantleStorePrefix in
  let _store_dir_ok = ca_manifest.mantle_store_dir | _MantleStorePrefix in
  let _state_dir_ok = ca_manifest.unified_state_dir | _UnifiedMantleStateDir in
  let _overlay_state_ok = ca_manifest.layer1_store_overlay.state_dir | _UnifiedMantleStateDir in
  let _roots_ok = ca_manifest.replicated_roots | _CanonicalReplicatedRoots in
  let _quorum_ok = ca_manifest.hyperstore_quorum | _HyperstoreQuorumCount in
  let active_legacy = _active_legacy_silos_for_host host_name inv in
  let _legacy_budget_ok = active_legacy | _LegacySiloBudget host_name in

  let checks = [
    _check_machine,
    _check_required_instances,
    # Item 1: /mantle/store prefix + FUSE3 lazy-store unit
    _assert_true host_name "mantle-fleet exports /mantle/store prefix" (
      mf_host.environment.KILN_MANTLE_STORE_PREFIX == _canonical_store_prefix
    ),
    _assert_true host_name "mantle-ca-plane provisions /mantle/store tmpfile" (
      std.array.elem "d /mantle/store 0755 root root -" ca_host.tmpfiles
    ),
    _assert_true host_name "mantle-ca-plane emits FUSE3 mantle-lazy-store.service with ConditionPathExists=/dev/fuse" (
      std.record.has_field "mantle-lazy-store.service" ca_host.units
      && lazy_unit.ConditionPathExists == "/dev/fuse"
      && std.array.elem "mantle-cas-http.service" lazy_unit.After
      && std.string.contains "lazy-mount" lazy_script
    ),
    # Item 2: Unified /var/lib/kiln-mantle/state + Hyperstore env & quorum >= 2
    _assert_true host_name "mantle-fleet unifies state dir in environment & 50-mantle-ca-plane.conf" (
      mf_host.environment.ONIX_MANTLE_STATE_DIR == _canonical_state_dir
      && mf_host.environment.KILN_MANTLE_STATE == _canonical_state_dir
      && mf_host.environment.CRUNCH_STATE_DIR == _canonical_state_dir
      && std.string.contains "ONIX_MANTLE_STATE_DIR=/var/lib/kiln-mantle/state" env_d_conf
      && std.string.contains "KILN_MANTLE_STATE=/var/lib/kiln-mantle/state" env_d_conf
      && std.string.contains "CRUNCH_STATE_DIR=/var/lib/kiln-mantle/state" env_d_conf
      && std.string.contains "MANTLE_HYPERSTORE_CAS_URL=http://127.0.0.1:7780" env_d_conf
      && std.string.contains "MANTLE_HYPERSTORE_QUORUM=2" env_d_conf
      && std.string.contains "MANTLE_EVAL_CACHE_CAS_URL=http://127.0.0.1:7780" env_d_conf
      && std.string.contains "ONIX_LOWERING_CACHE_DIR=/var/lib/kiln-mantle/hyperstore/onix-lowering" env_d_conf
      && std.string.contains "VERUS_Z3_HYPERSTORE_DOMAIN=verus-z3" env_d_conf
      && std.string.contains "MANTLE_CAS_UCAN_TOKEN_FILE=/run/mantle-ca/cas-put.ucan" env_d_conf
      && std.string.contains "MANTLE_HYPERSTORE_QUORUM" hyperstore_env_nu
    ),
    _assert_true host_name "mantle-cas-http.service uses unified state dir" (
      std.array.elem "ONIX_MANTLE_STATE_DIR=/var/lib/kiln-mantle/state" cas_svc.Environment
      && std.array.elem "KILN_MANTLE_STATE=/var/lib/kiln-mantle/state" cas_svc.Environment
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
    _assert_true host_name "mantle-fleet enforces UCAN verifying key and ExecStartPre keygen on mantle-cas-http.service" (
      std.record.has_field "ExecStartPre" cas_svc
      && (cas_svc.Environment |> std.array.any (fun e => std.string.is_match "^MANTLE_CAS_UCAN_VERIFYING_KEY_FILE=/" e))
    ),
    _assert_true host_name "mantle-ca-plane wires mantle-ca-ucan-mint.{service,timer} and Merkle receipts" (
      std.record.has_field "mantle-ca-ucan-mint.service" ca_host.units
      && std.record.has_field "mantle-ca-ucan-mint.timer" ca_host.units
      && std.string.contains "ucan mint" mint_script
      && std.string.contains "receipt append --kind sync" sync_script
      && std.string.contains "receipt append --kind ratchet" ratchet_script
    ),
    # Item 5: All 5 canonical replicated roots in sync runner
    _assert_true host_name "mantle-ca-plane run-ca-sync.nu replicates all 5 canonical control-plane roots" (
      _canonical_replicated_roots
      |> std.array.all (fun root_name => std.string.contains root_name sync_script)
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
    # Item 7: app-state-root support + LegacySiloBudget verified above
    _assert_true host_name "mantle-ca-plane supports app-state-root snapshotting for legacy silos" (
      std.string.contains "app-state-root" sync_script
      && std.string.contains "app_state_root" sync_script
    ),
  ]
  in
  std.seq _prefix_ok (
    std.seq _store_dir_ok (
      std.seq _state_dir_ok (
        std.seq _overlay_state_ok (
          std.seq _roots_ok (
            std.seq _quorum_ok (
              std.seq _legacy_budget_ok (
                std.array.all (fun ok => ok) checks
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
  canonical_replicated_roots = _canonical_replicated_roots,
  min_hyperstore_quorum = _min_hyperstore_quorum,
  legacy_stateful_services = _legacy_stateful_services,
  legacy_silo_budgets = _legacy_silo_budgets,

  # Predicates & validators
  is_mantle_store_prefix = _is_mantle_store_prefix,
  validate_mantle_store_prefix = _validate_mantle_store_prefix,
  is_unified_mantle_state_dir = _is_unified_mantle_state_dir,
  validate_unified_mantle_state_dir = _validate_unified_mantle_state_dir,
  is_valid_root_name = _is_valid_root_name,
  is_canonical_replicated_roots = _is_canonical_replicated_roots,
  validate_canonical_replicated_roots = _validate_canonical_replicated_roots,
  is_hyperstore_quorum_count = _is_hyperstore_quorum_count,
  validate_hyperstore_quorum_count = _validate_hyperstore_quorum_count,
  is_safe_ucan_path = _is_safe_ucan_path,
  validate_ucan_path = _validate_ucan_path,
  is_safe_lazy_mount_dir = _is_safe_lazy_mount_dir,
  validate_lazy_mount_dir = _validate_lazy_mount_dir,
  validate_legacy_silo_budget = _validate_legacy_silo_budget,

  # Compile-time Nickel contracts
  MantleStorePrefix = _MantleStorePrefix,
  UnifiedMantleStateDir = _UnifiedMantleStateDir,
  CanonicalReplicatedRoots = _CanonicalReplicatedRoots,
  HyperstoreQuorumCount = _HyperstoreQuorumCount,
  SafeUcanPath = _SafeUcanPath,
  LazyMountDir = _LazyMountDir,
  LegacySiloBudget = _LegacySiloBudget,

  # Inventory inspection & all-8 convergence assertion
  active_legacy_silos_for_host = _active_legacy_silos_for_host,
  assert_host_ca_plane_converged = _assert_host_ca_plane_converged,
}
