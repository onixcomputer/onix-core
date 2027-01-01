# Declarative OnixOS 6-Layer Distributed CA Store Plane convergence module.
#
# Converges all 6 Distributed CA Store layers on `aspen2` (primary, 10s jitter)
# and `aspen3` (failover, 90s jitter) with zero Nix binaries, zero Clan `vars/`,
# zero Python/POSIX shell scripts, and fail-closed Nickel contracts:
#   - Layer 1: Distributed Lazy Store & Unified Host State Overlay (`mantle ca-store`)
#   - Layer 2: Immutable CA `tree://<blake3>` Source Snapshots (`%{state_root}/trees`)
#   - Layer 3: Unified Fleet CA Hyperstore (`mantle hyperstore`, `%{state_root}/hyperstore`)
#   - Layer 4: CA Merkle Receipt Logs (`mantle receipt`, `%{state_root}/receipts`)
#   - Layer 5: Replicated 32-Byte CA Roots (`mantle root`, `%{state_root}/roots`)
#   - Layer 6: Capability-Addressed UCAN Policy + `onix-creds-agent` AF_UNIX socket + Aspen Vault
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let ca_contracts = import "../lib/ca-store-contracts.ncl" in
  let is_valid_unix_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_valid_host_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 128
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]*$" v
  in
  let is_valid_host_role = fun v =>
    std.is_string v && (v == "primary" || v == "failover")
  in
  let is_valid_systemd_duration = fun v =>
    std.is_string v
    && std.string.is_match "^[1-9][0-9]*(s|sec|m|min|h|hr|d)$" v
  in
  let is_valid_state_root = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/tmp" || std.string.is_match "^/tmp/" v)
    && !(v == "/var/tmp" || std.string.is_match "^/var/tmp/" v)
    && !(v == "/run" || std.string.is_match "^/run/" v)
  in
  let is_valid_mantle_store_dir = fun v =>
    ca_contracts.is_mantle_store_prefix v
  in
  let is_valid_backed_state_dir = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(std.string.contains ".." v)
  in
  let is_valid_http_url = fun v =>
    if !(std.is_string v) || !(std.string.is_match "^https?://[A-Za-z0-9._:-]+(/[A-Za-z0-9._/-]*)?$" v) then
      false
    else if std.string.contains ".." v then
      false
    else
      let scheme_len = if std.string.is_match "^https://" v then 8 else 7 in
      let rest = std.string.substring scheme_len (std.string.length v) v in
      let authority = std.array.first (std.string.split "/" rest) in
      let host = std.array.first (std.string.split ":" authority) in
      std.string.length host > 0
      && host != "0.0.0.0"
      && !(std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\\." host)
  in
  let is_valid_peers_file = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
  in
  let is_valid_creds_socket = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && credentials.is_valid_local_secret_path v
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/run/artifacts" || std.string.is_match "^/run/artifacts/" v)
  in
  let is_valid_exec_bin = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(credentials.is_forbidden_secret_path v)
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(std.string.is_match "(^|/)nix(-store)?$" v)
  in
  let HostName =
    std.contract.custom (fun label value =>
      if is_valid_host_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid host_name '%{std.to_string value}': must be a non-empty hostname without '..' or whitespace"
        |> std.contract.blame
    )
  in
  let HostRole =
    std.contract.custom (fun label value =>
      if is_valid_host_role value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid host_role '%{std.to_string value}': must be strictly 'primary' or 'failover'"
        |> std.contract.blame
    )
  in
  let StateRootPath =
    std.contract.custom (fun label value =>
      if is_valid_state_root value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state_root '%{std.to_string value}': must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets without '..'"
        |> std.contract.blame
    )
  in
  let MantleStoreDir = ca_contracts.MantleStorePrefix in
  let SafeBackedStateDir =
    std.contract.custom (fun label value =>
      if is_valid_backed_state_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid ca_backed_state_dirs entry '%{std.to_string value}': must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'"
        |> std.contract.blame
    )
  in
  let HttpUrl =
    std.contract.custom (fun label value =>
      if is_valid_http_url value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid HTTP URL '%{std.to_string value}': must be a single-line http(s):// URL (rejecting 0.0.0.0, CGNAT 100.64.0.0/10, '..' and whitespace)"
        |> std.contract.blame
    )
  in
  let PeersFilePath =
    std.contract.custom (fun label value =>
      if is_valid_peers_file value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid peers_file '%{std.to_string value}': must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'"
        |> std.contract.blame
    )
  in
  let CredsSocketPath =
    std.contract.custom (fun label value =>
      if is_valid_creds_socket value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid creds_socket '%{std.to_string value}': must be a safe AF_UNIX socket path outside /run/secrets/, /run/artifacts/, and /nix/store/ without '..'"
        |> std.contract.blame
    )
  in
  let SystemdDuration =
    std.contract.custom (fun label value =>
      if is_valid_systemd_duration value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid systemd duration '%{std.to_string value}': expected positive duration like 5min, 45s, 10s, or 90s"
        |> std.contract.blame
    )
  in
  let ExecBinPath =
    std.contract.custom (fun label value =>
      if is_valid_exec_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid binary path '%{std.to_string value}': must be a safe non-root absolute executable path outside /nix/store and /run/secrets (zero nix binaries)"
        |> std.contract.blame
    )
  in
  let _validate_settings_impl = fun cfg =>
    if !(is_valid_unix_name cfg.user) then
      'Error { message = "mantle-ca-plane: user must be a valid Unix account name" }
    else if !(is_valid_unix_name cfg.group) then
      'Error { message = "mantle-ca-plane: group must be a valid Unix group name" }
    else if !(is_valid_host_name cfg.host_name) then
      'Error { message = "mantle-ca-plane: host_name must be a non-empty hostname without '..' or whitespace" }
    else if !(is_valid_host_role cfg.host_role) then
      'Error { message = "mantle-ca-plane: host_role must be strictly 'primary' or 'failover'" }
    else if !(is_valid_state_root cfg.state_root) then
      'Error { message = "mantle-ca-plane: state_root must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, /run, and /run/secrets without '..'" }
    else if !(is_valid_mantle_store_dir cfg.mantle_store_dir) then
      'Error { message = "mantle-ca-plane: mantle_store_dir must be a non-empty absolute path starting with '/mantle/' and equal '/mantle/store'" }
    else if !(ca_contracts.is_unified_mantle_state_dir cfg.unified_state_dir) then
      'Error { message = "mantle-ca-plane: unified_state_dir must equal '/var/lib/kiln-mantle/state' (rejects legacy /root/.local/state/onix or ~/.local/state/crunch)" }
    else if !(ca_contracts.is_safe_lazy_mount_dir cfg.lazy_mount_dir) then
      'Error { message = "mantle-ca-plane: lazy_mount_dir must be a safe absolute path under /mantle/ distinct from /mantle/store without '..'" }
    else if !(ca_contracts.is_safe_ucan_path cfg.ucan_key_dir) then
      'Error { message = "mantle-ca-plane: ucan_key_dir must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'" }
    else if !(ca_contracts.is_safe_ucan_path cfg.ucan_token_file) then
      'Error { message = "mantle-ca-plane: ucan_token_file must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'" }
    else if !(ca_contracts.is_hyperstore_quorum_count cfg.hyperstore_quorum) then
      'Error { message = "mantle-ca-plane: hyperstore_quorum must be an integer >= 2" }
    else if !(ca_contracts.is_bounded_peer_timeout_ms cfg.peer_timeout_ms) then
      'Error { message = "mantle-ca-plane: peer_timeout_ms must be an integer in 100..=2500 (BoundedPeerTimeoutMs)" }
    else if !(ca_contracts.is_seeded_lazy_store_roots cfg.lazy_store_roots) then
      ca_contracts.validate_seeded_lazy_store_roots cfg.lazy_store_roots
    else if !(ca_contracts.is_ca_model_assets cfg.ca_model_assets) then
      ca_contracts.validate_ca_model_assets cfg.ca_model_assets
    else if !(ca_contracts.is_canonical_replicated_roots cfg.replicated_roots) then
      'Error { message = "mantle-ca-plane: replicated_roots must contain all 7 canonical control-plane roots (receipt-chain-head, lattice-store-root, pathinfo-root, tree-main-kiln, tree-main-onix-core, app-state-root, model-assets-root)" }
    else if !(std.is_array cfg.ca_backed_state_dirs) || !(std.array.all is_valid_backed_state_dir cfg.ca_backed_state_dirs) then
      'Error { message = "mantle-ca-plane: ca_backed_state_dirs entries must be safe non-root absolute paths outside /nix/store and /run/secrets without '..'" }
    else if !(is_valid_http_url cfg.cas_url) then
      'Error { message = "mantle-ca-plane: cas_url must be a valid single-line http(s):// URL (rejecting 0.0.0.0, CGNAT, and '..')" }
    else if !(is_valid_peers_file cfg.peers_file) then
      'Error { message = "mantle-ca-plane: peers_file must be a safe non-root absolute path outside /nix/store and /run/secrets without '..'" }
    else if !(is_valid_creds_socket cfg.creds_socket) then
      'Error { message = "mantle-ca-plane: creds_socket must be a safe AF_UNIX socket path rejecting /run/secrets/, /run/artifacts/, /nix/store/, and '..'" }
    else if !(is_valid_http_url cfg.aspen_vault_url) then
      'Error { message = "mantle-ca-plane: aspen_vault_url must be a valid single-line http(s):// URL (rejecting 0.0.0.0, CGNAT, and '..')" }
    else if !(is_valid_systemd_duration cfg.sync_interval) then
      'Error { message = "mantle-ca-plane: sync_interval must be a valid positive systemd duration (e.g. 5min)" }
    else if !(is_valid_systemd_duration cfg.randomized_delay_sec) then
      'Error { message = "mantle-ca-plane: randomized_delay_sec must be a valid positive systemd duration (e.g. 10s, 90s)" }
    else if !(is_valid_systemd_duration cfg.on_boot_sec) then
      'Error { message = "mantle-ca-plane: on_boot_sec must be a valid positive systemd duration (e.g. 45s)" }
    else if !(is_valid_exec_bin cfg.mantle_bin) then
      'Error { message = "mantle-ca-plane: mantle_bin must be a safe non-store absolute executable path without '..' or nix binaries" }
    else if !(is_valid_exec_bin cfg.nu_bin) then
      'Error { message = "mantle-ca-plane: nu_bin must be a safe non-store absolute executable path without '..' or nix binaries" }
    else if !(disk_headroom.is_positive_int cfg.timeout_start_sec) || cfg.timeout_start_sec > 3600 then
      'Error { message = "mantle-ca-plane: timeout_start_sec must be a positive integer in 1..=3600" }
    else if std.record.has_field "lazy_store_enable" cfg && !(std.is_bool cfg.lazy_store_enable) then
      'Error { message = "mantle-ca-plane: lazy_store_enable must be a Bool" }
    else if std.record.has_field "unify_blobs_enable" cfg && !(std.is_bool cfg.unify_blobs_enable) then
      'Error { message = "mantle-ca-plane: unify_blobs_enable must be a Bool" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/mantle-ca-plane",
        description = "Declarative OnixOS 6-Layer Distributed CA Store plane convergence service uniting store overlay, tree cache, hyperstore, Merkle receipt log, replicated 32-byte CA roots, and capability-addressed UCAN / onix-creds-agent policy with zero Nix and zero Clan vars.",
        categories = ["onixos", "mantle", "cas", "security"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS manifests (/etc/mantle-ca/{ca-plane.json,ucan-policy.json}), pure-Nushell convergence runner (/etc/mantle-ca/run-ca-sync.nu), tmpfiles, and hardened mantle-ca-sync.{service,timer}.",
          },
        ],
      },
      packages = [
        "mantle-bin",
        "nushell",
      ],
      roles.host =
        {
          user
            | doc "Unprivileged Unix account owning state_root and running mantle-ca-sync.service."
            | onix.UnixName
            | default
            = "brittonr",
          group
            | doc "Primary Unix group owning state_root."
            | onix.UnixName
            | default
            = "brittonr",
          host_name
            | doc "Non-empty logical hostname participating in the Distributed CA Store plane."
            | HostName
            | default
            = "aspen2",
          host_role
            | doc "Convergence fleet role: strictly 'primary' or 'failover'."
            | HostRole
            | default
            = "primary",
          state_root
            | doc "Persistent root directory uniting state, trees, hyperstore, receipts, and roots (outside /nix/store, /tmp, /var/tmp, /run)."
            | StateRootPath
            | default
            = "/var/lib/kiln-mantle",
          mantle_store_dir
            | doc "Declarative content-addressed Mantle store directory (locked to /mantle/store via MantleStorePrefix)."
            | MantleStoreDir
            | default
            = "/mantle/store",
          unified_state_dir
            | doc "Unified Mantle host state directory locked to /var/lib/kiln-mantle/state via UnifiedMantleStateDir."
            | ca_contracts.UnifiedMantleStateDir
            | default
            = "/var/lib/kiln-mantle/state",
          lazy_mount_dir
            | doc "FUSE3 lazy Mantle store mountpoint under /mantle/ (distinct from /mantle/store, rejects '..')."
            | ca_contracts.LazyMountDir
            | default
            = "/mantle/lazy-store",
          ucan_key_dir
            | doc "Directory holding Ed25519 UCAN signing and verifying keys (0700)."
            | ca_contracts.SafeUcanPath
            | default
            = "/var/lib/kiln-mantle/ucan",
          ucan_token_file
            | doc "Runtime path where the attenuated 3600s cas:put UCAN bearer token is minted atomically (mode 0600)."
            | ca_contracts.SafeUcanPath
            | default
            = "/run/mantle-ca/cas-put.ucan",
          hyperstore_quorum
            | doc "Minimum Hyperstore peer verification quorum count (locked >= 2 via HyperstoreQuorumCount)."
            | ca_contracts.HyperstoreQuorumCount
            | default
            = 2,
          peer_timeout_ms
            | doc "Bounded peer connect/read-through timeout in milliseconds (100..=2500) preventing 10s offline-peer stalls."
            | ca_contracts.BoundedPeerTimeoutMs
            | default
            = 1500,
          lazy_store_roots
            | doc "Declarative seeded FUSE3 lazy-store roots and local/RFC1918 CAS substituters emitted to /etc/mantle-ca/lazy-store-roots.json."
            | ca_contracts.SeededLazyStoreRoots
            | default
            = {
              store_paths = ["/mantle/store/mantle-current"],
              substituters = ["http://127.0.0.1:7780"],
            },
          ca_model_assets
            | doc "Declarative CA-backed model weights and benchmark fixture entries indexed into model-assets-root."
            | ca_contracts.CaModelAssets
            | default
            = [],
          replicated_roots
            | doc "Canonical control-plane CA roots replicated across the fleet (must include all 7 canonical roots)."
            | ca_contracts.CanonicalReplicatedRoots
            | default
            = [
              "receipt-chain-head",
              "lattice-store-root",
              "pathinfo-root",
              "tree-main-kiln",
              "tree-main-onix-core",
              "app-state-root",
              "model-assets-root",
            ],
          ca_backed_state_dirs
            | doc "Optional legacy app state/config directories snapshotted into app-state-root + Merkle receipt (Item 7)."
            | Array SafeBackedStateDir
            | default
            = [],
          cas_url
            | doc "Local Aspen CAS loopback HTTP URL (default http://127.0.0.1:7780)."
            | HttpUrl
            | default
            = "http://127.0.0.1:7780",
          peers_file
            | doc "Declarative direct-LAN Iroh CAS peer manifest path."
            | PeersFilePath
            | default
            = "/etc/kiln/mantle-cas-peers.json",
          creds_socket
            | doc "Capability-addressed onix-creds-agent AF_UNIX socket path (rejects /run/secrets/, /run/artifacts/, and /nix/store/)."
            | CredsSocketPath
            | default
            = "/run/onix-creds/socket",
          aspen_vault_url
            | doc "Local Aspen Vault Authority loopback HTTP URL (default http://127.0.0.1:8443 matching aspen-vault.ncl on aspen2/aspen3)."
            | HttpUrl
            | default
            = "http://127.0.0.1:8443",
          sync_interval
            | doc "Systemd OnUnitActiveSec interval between CA-plane convergence ticks."
            | SystemdDuration
            | default
            = "5min",
          randomized_delay_sec
            | doc "Systemd RandomizedDelaySec jitter ('10s' on primary, '90s' on failover)."
            | SystemdDuration
            | default
            = "10s",
          on_boot_sec
            | doc "Systemd OnBootSec delay before the initial CA-plane convergence tick."
            | SystemdDuration
            | default
            = "45s",
          mantle_bin
            | doc "Absolute non-store path to the mantle executable."
            | ExecBinPath
            | default
            = "/run/current-system/sw/bin/mantle",
          nu_bin
            | doc "Absolute non-store path to the Nushell executable."
            | ExecBinPath
            | default
            = "/run/current-system/sw/bin/nu",
          timeout_start_sec
            | doc "Bounded systemd TimeoutStartSec in seconds (1..=3600)."
            | onix.PositiveInteger
            | default
            = 120,
          lazy_store_enable
            | doc "Enable the host-visible FUSE3 lazy Mantle store mount (mantle-lazy-store.service, WantedBy=multi-user.target)."
            | Bool
            | default
            = true,
          unify_blobs_enable
            | doc "Run idempotent 'mantle ca-store unify-blobs --state-dir ... --cas-dir ... --json' on every mantle-ca-sync tick to continuously deduplicate blobs into Aspen CAS objects."
            | Bool
            | default
            = true,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let _validated =
        _validate_settings_impl cfg
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let dir_state | ca_contracts.UnifiedMantleStateDir = cfg.unified_state_dir in
      let dir_cas = "%{cfg.state_root}/cas" in
      let dir_trees = "%{cfg.state_root}/trees" in
      let dir_hyperstore = "%{cfg.state_root}/hyperstore" in
      let dir_receipts = "%{cfg.state_root}/receipts" in
      let dir_roots = "%{cfg.state_root}/roots" in
      let ucan_token_dir = disk_headroom.parent_dir cfg.ucan_token_file in
      let sync_script_path = "/etc/mantle-ca/run-ca-sync.nu" in
      let mint_script_path = "/etc/mantle-ca/mint-ucan-token.nu" in
      let lazy_script_path = "/etc/mantle-ca/launch-lazy-store.nu" in
      let exec_mantle_script_path = "/etc/mantle-ca/exec-mantle.nu" in
      let lazy_roots_etc_path = "/etc/mantle-ca/lazy-store-roots.json" in
      let timeout_str = std.to_string cfg.timeout_start_sec in
      let quorum_str = std.to_string cfg.hyperstore_quorum in
      let peer_timeout_ms_str = std.to_string cfg.peer_timeout_ms in
      let eff_lazy_store_enable =
        if std.record.has_field "lazy_store_enable" cfg then
          cfg.lazy_store_enable
        else
          true
      in
      let eff_unify_blobs_enable =
        if std.record.has_field "unify_blobs_enable" cfg then
          cfg.unify_blobs_enable
        else
          true
      in
      let unify_blobs_enable_str = if eff_unify_blobs_enable then "true" else "false" in
      let backed_dirs_json = std.serialize 'Json cfg.ca_backed_state_dirs in
      let model_assets_json = std.serialize 'Json cfg.ca_model_assets in
      let lazy_store_roots_json =
        std.serialize 'Json {
          schema = "mantle.lazy-store-roots.v1",
          store_paths = cfg.lazy_store_roots.store_paths,
          substituters = cfg.lazy_store_roots.substituters,
        }
        ++ "\n"
      in
      let ca_plane_json =
        std.serialize 'Json {
          schema = "mantle.ca-plane-manifest.v1",
          host_name = cfg.host_name,
          host_role = cfg.host_role,
          state_root = cfg.state_root,
          unified_state_dir = dir_state,
          store_prefix = cfg.mantle_store_dir,
          mantle_store_dir = cfg.mantle_store_dir,
          lazy_mount_dir = cfg.lazy_mount_dir,
          lazy_store_enable = eff_lazy_store_enable,
          unify_blobs_enable = eff_unify_blobs_enable,
          lazy_store_roots = cfg.lazy_store_roots,
          lazy_store_roots_file = lazy_roots_etc_path,
          exec_mantle_script = exec_mantle_script_path,
          ucan_key_dir = cfg.ucan_key_dir,
          ucan_token_file = cfg.ucan_token_file,
          hyperstore_quorum = cfg.hyperstore_quorum,
          peer_timeout_ms = cfg.peer_timeout_ms,
          replicated_roots = cfg.replicated_roots,
          ca_backed_state_dirs = cfg.ca_backed_state_dirs,
          ca_model_assets = cfg.ca_model_assets,
          cas_url = cfg.cas_url,
          peers_file = cfg.peers_file,
          aspen_vault_url = cfg.aspen_vault_url,
          sync_interval = cfg.sync_interval,
          randomized_delay_sec = cfg.randomized_delay_sec,
          mantle_bin = cfg.mantle_bin,
          nu_bin = cfg.nu_bin,
          layer1_store_overlay = {
            store_prefix = cfg.mantle_store_dir,
            lazy_mount_dir = cfg.lazy_mount_dir,
            state_dir = dir_state,
            cas_url = cfg.cas_url,
            peers_file = cfg.peers_file,
          },
          layer2_tree_cache_dir = dir_trees,
          layer3_hyperstore_dir = dir_hyperstore,
          layer3_hyperstore_quorum = cfg.hyperstore_quorum,
          layer4_receipts_dir = dir_receipts,
          layer5_roots_dir = dir_roots,
          layer5_replicated_roots = cfg.replicated_roots,
          layer6_creds_socket = cfg.creds_socket,
          layer6_ucan_key_dir = cfg.ucan_key_dir,
          layer6_ucan_token_file = cfg.ucan_token_file,
          layer6_zero_clan_vars = true,
          ucan_policy_file = "/etc/mantle-ca/ucan-policy.json",
        }
        ++ "\n"
      in
      let ucan_policy_json =
        std.serialize 'Json {
          schema = "mantle.ucan-policy.v1",
          host_name = cfg.host_name,
          host_role = cfg.host_role,
          capabilities = [
            "cas:put",
            "cas:promote",
            "root:set",
            "receipt:append",
          ],
          max_ttl_secs = 3600,
          max_ttl = "3600s",
          require_ed25519 = true,
          forbid_clan_vars = true,
          creds_socket = cfg.creds_socket,
          aspen_vault_url = cfg.aspen_vault_url,
          resource_prefixes = [
            "/v1/cas/objects/",
            "/v1/cas/narinfo/",
            "/v1/cas/eval-cache/",
            "/v1/cas/abi-meta/",
          ],
        }
        ++ "\n"
      in
      let mint_ucan_token_nu =
        m%%"
          #!%%{cfg.nu_bin}
          # Pure-Nushell Ed25519 UCAN token minter for Distributed CA Store writes.
          # Managed by OnixOS module onix-core/mantle-ca-plane.
          # Runs under systemd UMask=0077 so minted tokens have mode 0600 atomically.

          def main []: nothing -> nothing {
            let host_name = ($env.MANTLE_CA_HOST_NAME? | default %%{disk_headroom.nu_quote cfg.host_name})
            let ucan_key_dir = ($env.MANTLE_CA_UCAN_KEY_DIR? | default %%{disk_headroom.nu_quote cfg.ucan_key_dir})
            let ucan_token_file = ($env.MANTLE_CAS_UCAN_TOKEN_FILE? | default %%{disk_headroom.nu_quote cfg.ucan_token_file})
            let mantle_bin_cfg = ($env.MANTLE_CA_MANTLE_BIN? | default %%{disk_headroom.nu_quote cfg.mantle_bin})
            let mantle_bin = if ($mantle_bin_cfg | path exists) {
              $mantle_bin_cfg
            } else {
              which mantle | get -o 0.path | default $mantle_bin_cfg
            }

            mkdir $ucan_key_dir
            let token_dir = ($ucan_token_file | path dirname)
            mkdir $token_dir

            let probe = (try { ^$mantle_bin ucan --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
            if $probe.exit_code != 0 {
              print -e "mantle-ca-ucan-mint: mantle binary does not support 'mantle ucan'; skipping transitional mint"
              return
            }

            let signing_key = ($ucan_key_dir | path join "ucan-signing.key")
            if not ($signing_key | path exists) {
              let gen = (^$mantle_bin ucan keygen --out-dir $ucan_key_dir --json | complete)
              if $gen.exit_code != 0 {
                print -e $"mantle-ca-ucan-mint: mantle ucan keygen failed: ($gen.stderr | str trim)"
                exit $gen.exit_code
              }
            }

            let mint_res = (
              ^$mantle_bin ucan mint
                --signing-key $signing_key
                --audience $host_name
                --cap cas:put
                --cap cas:promote
                --cap root:set
                --cap receipt:append
                --resource /v1/cas/
                --ttl-secs 3600
                --json
              | complete
            )
            if $mint_res.exit_code != 0 {
              print -e $"mantle-ca-ucan-mint: mantle ucan mint failed: ($mint_res.stderr | str trim)"
              exit $mint_res.exit_code
            }

            let parsed = (try { $mint_res.stdout | from json } catch { null })
            let token = if $parsed != null {
              $parsed | get -o token | default ""
            } else {
              $mint_res.stdout | str trim
            }
            if ($token | str trim | is-empty) {
              print -e "mantle-ca-ucan-mint: minted UCAN token output was empty"
              exit 1
            }

            let base = ($ucan_token_file | path basename)
            let tmp = ($token_dir | path join $".($base).(random uuid).tmp")
            $"($token | str trim)\n" | save -f $tmp
            mv -f $tmp $ucan_token_file
          }
        "%%
      in
      let launch_lazy_store_nu =
        m%%"
          #!%%{cfg.nu_bin}
          # Pure-Nushell safe FUSE3 lazy Mantle store launcher.
          # Managed by OnixOS module onix-core/mantle-ca-plane.
          # Prefers /var/lib/kiln-mantle/lazy-store-roots.json if present & populated,
          # auto-discovers live /mantle/store/* relocated paths when present, and
          # automatically seeds from /etc/mantle-ca/lazy-store-roots.json so
          # mantle-lazy-store.service mounts FUSE3 /mantle/lazy-store cleanly without
          # crash-looping.

          def is-valid-store-basename [base: string]: nothing -> bool {
            ($base =~ '^[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$')
          }

          def filter-valid-store-paths [paths: list<any>, mantle_store_dir: string]: nothing -> list<string> {
            let prefix = $"($mantle_store_dir)/"
            let placeholder = $"($mantle_store_dir)/mantle-current"
            $paths
            | each { |p| $p | into string | str trim }
            | where { |s|
                let valid_prefix = (($s | str starts-with $prefix) or ($s | str starts-with "/nix/store/"))
                let base = ($s | path basename)
                (not ($s | str contains "..")) and $valid_prefix and (($s == $placeholder) or (is-valid-store-basename $base))
              }
            | uniq
          }

          def filter-valid-substituters [subs: list<any>]: nothing -> list<string> {
            $subs
            | each { |s| $s | into string | str trim }
            | where { |s| ($s | str starts-with "http://") or ($s | str starts-with "https://") }
            | uniq
          }

          def load-roots-file [manifest_path: string, mantle_store_dir: string]: nothing -> record<store_paths: list<string>, substituters: list<string>> {
            if not ($manifest_path | path exists) {
              return { store_paths: [], substituters: [] }
            }
            let doc = (try { open --raw $manifest_path | from json } catch { null })
            if $doc == null {
              return { store_paths: [], substituters: [] }
            }
            let raw_paths = ($doc | get -o store_paths | default [])
            let raw_subs = ($doc | get -o substituters | default [])
            {
              store_paths: (filter-valid-store-paths $raw_paths $mantle_store_dir)
              substituters: (filter-valid-substituters $raw_subs)
            }
          }

          def discover-relocated-store-paths [mantle_store_dir: string]: nothing -> list<string> {
            if not ($mantle_store_dir | path exists) {
              return []
            }
            let entries = (try { ls $mantle_store_dir } catch { [] })
            $entries
            | get -o name
            | default []
            | each { |p| $p | into string | str trim }
            | where { |p|
                let base = ($p | path basename)
                (not ($base | str starts-with ".")) and ($p | path exists) and (is-valid-store-basename $base)
              }
            | sort
            | uniq
          }

          def is-fuse-mounted [target: string]: nothing -> bool {
            if not ("/proc/mounts" | path exists) {
              return false
            }
            let raw = (try { open --raw /proc/mounts } catch { "" })
            $raw
            | lines
            | any { |line|
                let cols = ($line | split row " ")
                (($cols | length) >= 3) and (($cols | get 1) == $target) and (($cols | get 2) | str starts-with "fuse")
              }
          }

          def write-atomic-roots-json [dest: string, store_paths: list<string>, substituters: list<string>]: nothing -> nothing {
            let parent = ($dest | path dirname)
            mkdir $parent
            let base = ($dest | path basename)
            let tmp = ($parent | path join $".($base).(random uuid).tmp")
            let doc = {
              schema: "mantle.lazy-store-roots.v1"
              store_paths: $store_paths
              substituters: $substituters
            }
            (($doc | to json --indent 2) + "\n") | save -f $tmp
            mv -f $tmp $dest
          }

          def main []: nothing -> nothing {
            let state_root = ($env.MANTLE_CA_STATE_ROOT? | default %%{disk_headroom.nu_quote cfg.state_root})
            let unified_state_dir = ($env.MANTLE_CA_UNIFIED_STATE_DIR? | default %%{disk_headroom.nu_quote dir_state})
            let mantle_store_dir = ($env.MANTLE_CA_STORE_DIR? | default %%{disk_headroom.nu_quote cfg.mantle_store_dir})
            let lazy_mount_dir = ($env.MANTLE_CA_LAZY_MOUNT_DIR? | default %%{disk_headroom.nu_quote cfg.lazy_mount_dir})
            let cas_url = ($env.MANTLE_CA_CAS_URL? | default %%{disk_headroom.nu_quote cfg.cas_url})
            let peer_timeout_ms = ($env.MANTLE_CAS_PEER_TIMEOUT_MS? | default %%{disk_headroom.nu_quote peer_timeout_ms_str})
            let declarative_manifest = ($env.MANTLE_CA_LAZY_ROOTS_ETC? | default %%{disk_headroom.nu_quote lazy_roots_etc_path})
            let mantle_bin_cfg = ($env.MANTLE_CA_MANTLE_BIN? | default %%{disk_headroom.nu_quote cfg.mantle_bin})
            let mantle_bin = if ($mantle_bin_cfg | path exists) {
              $mantle_bin_cfg
            } else {
              which mantle | get -o 0.path | default $mantle_bin_cfg
            }

            $env.MANTLE_CAS_PEER_TIMEOUT_MS = $peer_timeout_ms

            if not ("/dev/fuse" | path exists) {
              print "mantle-lazy-store: /dev/fuse unavailable; exiting cleanly"
              return
            }

            if (is-fuse-mounted $lazy_mount_dir) {
              print $"mantle-lazy-store: ($lazy_mount_dir) already FUSE-mounted; exiting cleanly"
              return
            }

            let probe = (try { ^$mantle_bin store lazy-mount --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
            if $probe.exit_code != 0 {
              print "mantle-lazy-store: mantle store lazy-mount unavailable on current binary; exiting cleanly"
              return
            }

            mkdir $lazy_mount_dir

            # Prefer runtime /var/lib/kiln-mantle/lazy-store-roots.json when populated,
            # auto-discover live /mantle/store/* relocated paths when available (upgrading
            # stale placeholder or legacy /nix/store-only manifests once /mantle/store is
            # populated), and seed from declarative /etc/mantle-ca/lazy-store-roots.json otherwise.
            let roots_manifest = ($state_root | path join "lazy-store-roots.json")
            let runtime_doc = (load-roots-file $roots_manifest $mantle_store_dir)
            let etc_doc = (load-roots-file $declarative_manifest $mantle_store_dir)
            let discovered_paths = ((discover-relocated-store-paths $mantle_store_dir) | first 256)

            let default_placeholder = $"($mantle_store_dir)/mantle-current"
            let runtime_only_placeholder = (
              ($runtime_doc.store_paths | length) == 1
              and (($runtime_doc.store_paths | first) == $default_placeholder)
              and (not ($default_placeholder | path exists))
            )
            let runtime_only_legacy_nix = (
              ($runtime_doc.store_paths | is-not-empty)
              and ($runtime_doc.store_paths | all { |p| $p | str starts-with "/nix/store/" })
            )

            mut selected_paths = $runtime_doc.store_paths
            mut selected_subs = $runtime_doc.substituters
            mut should_seed_runtime = false

            if ($selected_paths | is-empty) or (($runtime_only_placeholder or $runtime_only_legacy_nix) and ($discovered_paths | is-not-empty)) {
              if ($discovered_paths | is-not-empty) {
                $selected_paths = $discovered_paths
              } else {
                $selected_paths = $etc_doc.store_paths
              }
              $should_seed_runtime = true
            }

            if ($selected_subs | is-empty) {
              if ($etc_doc.substituters | is-not-empty) {
                $selected_subs = $etc_doc.substituters
              } else {
                $selected_subs = [$cas_url]
              }
              $should_seed_runtime = true
            }

            if ($selected_paths | is-empty) {
              print $"mantle-lazy-store: no substituter root paths available in ($roots_manifest) or ($declarative_manifest); exiting cleanly"
              return
            }

            # If only the declarative placeholder exists before relocate-to-mantle-store.nu has run,
            # mount the host's live current-system closure root so /mantle/lazy-store is active immediately.
            let only_missing_placeholder = (
              (($selected_paths | length) == 1)
              and (($selected_paths | first) == $default_placeholder)
              and (not ($default_placeholder | path exists))
            )
            if $only_missing_placeholder {
              let live_sys = (try { "/run/current-system" | path expand } catch { "" })
              if (($live_sys | str starts-with "/nix/store/") or ($live_sys | str starts-with "/mantle/store/")) and ($live_sys | path exists) {
                $selected_paths = [$live_sys]
                $should_seed_runtime = true
              } else {
                print $"mantle-lazy-store: placeholder ($default_placeholder) not yet materialized; exiting cleanly"
                return
              }
            }

            if $should_seed_runtime {
              try {
                write-atomic-roots-json $roots_manifest $selected_paths $selected_subs
              } catch { |err|
                print -e $"mantle-lazy-store: warning seeding ($roots_manifest): ($err.msg? | default 'write failed')"
              }
            }

            let live_nix_subs = (
              $selected_subs
              | where { |sub|
                  let url = $"($sub | str trim --right --char '/')/nix-cache-info"
                  try { ((http get --max-time 2sec $url | into string) | str contains "StoreDir:") } catch { false }
                }
            )
            let live_cas_subs = (
              $selected_subs
              | where { |sub|
                  let url = $"($sub | str trim --right --char '/')/v1/cas/health"
                  try { (http get --max-time 2sec $url | into string | is-not-empty) } catch { false }
                }
            )
            let local_paths = ($selected_paths | where { |p| $p | path exists })

            # When a Nix binary-cache substituter responds to /nix-cache-info, mount all selected
            # paths for online lazy hydration. Otherwise, when local store paths already exist on
            # disk (native /mantle/store or local /nix/store + Aspen CAS HTTP on :7780), mount
            # those local paths via `mantle store lazy-mount`'s zero-network local fast path so
            # FUSE3 /mantle/lazy-store stays active cleanly without exiting inactive/dead.
            let mount_paths = if ($live_nix_subs | is-not-empty) {
              $selected_paths
            } else if ($local_paths | is-not-empty) {
              $local_paths
            } else {
              print $"mantle-lazy-store: offline with no /nix-cache-info substituter among ($selected_subs | str join ', ') and no local store roots; exiting cleanly"
              return
            }

            let effective_subs = if ($live_nix_subs | is-not-empty) {
              $live_nix_subs
            } else if ($live_cas_subs | is-not-empty) {
              $live_cas_subs
            } else {
              $selected_subs
            }

            let all_nix_paths = ($mount_paths | all { |p| $p | str starts-with "/nix/store/" })
            let effective_store_dir = if $all_nix_paths { "/nix/store" } else { $mantle_store_dir }
            let effective_state_dir = if $all_nix_paths { ($state_root | path join "lazy-nix-state") } else { $unified_state_dir }

            mut args = [
              "--state-dir" $effective_state_dir
              "--store-prefix" $effective_store_dir
              "--store" $effective_store_dir
              "store" "lazy-mount"
              "--mountpoint" $lazy_mount_dir
              "--trusted-public-key" "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
            ]
            for sub in $effective_subs {
              $args = ($args | append ["--substituter" $sub])
            }
            $args = ($args | append $mount_paths)

            ^$mantle_bin ...$args
            exit $env.LAST_EXIT_CODE
          }
        "%%
      in
      let exec_mantle_nu =
        m%%"
          #!%%{cfg.nu_bin}
          # Pure-Nushell /mantle/store preferred binary launcher.
          # Managed by OnixOS module onix-core/mantle-ca-plane.
          # Resolves /mantle/store/<store-basename>/bin/mantle when relocated, falling
          # back to the provided fallback binary path, and replaces itself via Nushell
          # built-in `exec` so /proc/<pid>/cmdline shows the target mantle binary directly.

          def --wrapped main [fallback: string, ...rest: string] {
            let store_base = ($fallback | path dirname | path dirname | path basename)
            let relocated = $"/mantle/store/($store_base)/bin/mantle"
            if ($store_base | is-not-empty) and (not ($store_base | str contains "..")) and ($relocated | path exists) {
              exec $relocated ...$rest
            } else {
              exec $fallback ...$rest
            }
          }
        "%%
      in
      let run_ca_sync_nu =
        m%%"
          #!%%{cfg.nu_bin}
          # Pure-Nushell 6-Layer Distributed CA Store Plane convergence runner.
          # Managed by OnixOS module onix-core/mantle-ca-plane.

          def compute-snapshot-digest [payload: string]: nothing -> record {
            let b3_bin = (which b3sum | get -o 0.path | default "")
            if ($b3_bin | is-not-empty) {
              let b3_res = ($payload | ^$b3_bin --no-names | complete)
              if $b3_res.exit_code == 0 {
                let hex = ($b3_res.stdout | str trim)
                if ($hex | str length) == 64 {
                  return {
                    algorithm: "blake3"
                    blake3: $hex
                    digest: $"blake3:($hex)"
                  }
                }
              }
            }
            let sha_hex = ($payload | hash sha256)
            {
              algorithm: "sha256"
              blake3: null
              digest: $"sha256:($sha_hex)"
            }
          }

          def write-atomic-json [dest: string, content: string]: nothing -> nothing {
            let dir = ($dest | path dirname)
            let base = ($dest | path basename)
            let tmp = ($dir | path join $".($base).(random uuid).tmp")
            $content | save -f $tmp
            mv -f $tmp $dest
          }

          def probe-subcommand [mantle_bin: string, subcmds: list<string>]: nothing -> bool {
            if ($mantle_bin | str trim | is-empty) {
              return false
            }
            let bin_exists = if ($mantle_bin | str starts-with "/") {
              $mantle_bin | path exists
            } else {
              (which $mantle_bin | is-not-empty)
            }
            if not $bin_exists {
              return false
            }
            let res = (try { ^$mantle_bin ...$subcmds --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
            $res.exit_code == 0
          }

          def normalize-hex64 [v: any]: nothing -> any {
            if $v == null {
              return null
            }
            let raw = ($v | into string | str trim)
            let stripped = ($raw | str replace -r '^(tree://|blake3:|b3:)' '')
            if (($stripped | str length) == 64) and ($stripped =~ '^[0-9a-f]{64}$') {
              $stripped
            } else {
              null
            }
          }

          def is-hex64 [v: any]: nothing -> bool {
            (normalize-hex64 $v) != null
          }

          def snapshot-dir-to-cas [mantle_bin: string, target_dir: string, cas_url: string]: nothing -> record {
            if not ($target_dir | path exists) {
              return { ok: false, root_blake3: null, uri: null, stderr: $"path missing: ($target_dir)" }
            }
            let res = (^$mantle_bin tree snapshot $target_dir --push --cas-url $cas_url --json | complete)
            let parsed = if $res.exit_code == 0 {
              try { $res.stdout | from json } catch { null }
            } else {
              null
            }
            let hex = if $parsed != null {
              normalize-hex64 ($parsed | get -o tree_root | default ($parsed | get -o root | default ($parsed | get -o uri | default null)))
            } else {
              null
            }
            {
              ok: (($res.exit_code == 0) and ($hex != null))
              root_blake3: $hex
              uri: (if $hex != null { $"tree://($hex)" } else { null })
              report: $parsed
              stderr: ($res.stderr | str trim)
            }
          }

          def set-and-sync-root [
            mantle_bin: string
            root_name: string
            root_hex: any
            host_name: string
            cas_url: string
            peers_file: string
          ]: nothing -> record {
            let hex = (normalize-hex64 $root_hex)
            if $hex == null {
              return {
                root_name: $root_name
                root_blake3: null
                set_ok: false
                sync_ok: false
                stderr: "no 64-hex digest available"
              }
            }
            let set_res = (^$mantle_bin root set --name $root_name --root $hex --host $host_name --cas-url $cas_url --json | complete)
            let sync_res = if ($peers_file | path exists) {
              ^$mantle_bin root sync --name $root_name --cas-url $cas_url --peers-file $peers_file --json | complete
            } else {
              ^$mantle_bin root sync --name $root_name --cas-url $cas_url --json | complete
            }
            {
              root_name: $root_name
              root_blake3: $hex
              set_exit_code: $set_res.exit_code
              set_ok: ($set_res.exit_code == 0)
              set_stderr: ($set_res.stderr | str trim)
              sync_exit_code: $sync_res.exit_code
              sync_ok: ($sync_res.exit_code == 0)
              sync_stderr: ($sync_res.stderr | str trim)
            }
          }

          def sync-existing-root [
            mantle_bin: string
            root_name: string
            cas_url: string
            peers_file: string
          ]: nothing -> record {
            let sync_res = if ($peers_file | path exists) {
              ^$mantle_bin root sync --name $root_name --cas-url $cas_url --peers-file $peers_file --json | complete
            } else {
              ^$mantle_bin root sync --name $root_name --cas-url $cas_url --json | complete
            }
            let get_res = (^$mantle_bin root get --name $root_name --cas-url $cas_url --json | complete)
            let parsed = if $get_res.exit_code == 0 {
              try { $get_res.stdout | from json } catch { null }
            } else {
              null
            }
            let hex = if $parsed != null {
              normalize-hex64 ($parsed | get -o root_blake3 | default ($parsed | get -o root | default ($parsed | get -o digest | default null)))
            } else {
              null
            }
            {
              root_name: $root_name
              root_blake3: $hex
              present: ($hex != null)
              sync_exit_code: $sync_res.exit_code
              sync_ok: ($sync_res.exit_code == 0)
              sync_stderr: ($sync_res.stderr | str trim)
            }
          }

          def main []: nothing -> nothing {
            let t0 = (date now)
            let host_name = ($env.MANTLE_CA_HOST_NAME? | default %%{disk_headroom.nu_quote cfg.host_name})
            let host_role = ($env.MANTLE_CA_HOST_ROLE? | default %%{disk_headroom.nu_quote cfg.host_role})
            let state_root = ($env.MANTLE_CA_STATE_ROOT? | default %%{disk_headroom.nu_quote cfg.state_root})
            let unified_state_dir = ($env.MANTLE_CA_UNIFIED_STATE_DIR? | default %%{disk_headroom.nu_quote dir_state})
            let mantle_store_dir = ($env.MANTLE_CA_STORE_DIR? | default %%{disk_headroom.nu_quote cfg.mantle_store_dir})
            let cas_url = ($env.MANTLE_CA_CAS_URL? | default %%{disk_headroom.nu_quote cfg.cas_url})
            let peers_file = ($env.MANTLE_CA_PEERS_FILE? | default %%{disk_headroom.nu_quote cfg.peers_file})
            let creds_socket = ($env.MANTLE_CA_CREDS_SOCKET? | default %%{disk_headroom.nu_quote cfg.creds_socket})
            let aspen_vault_url = ($env.MANTLE_CA_ASPEN_VAULT_URL? | default %%{disk_headroom.nu_quote cfg.aspen_vault_url})
            let ucan_key_dir = ($env.MANTLE_CA_UCAN_KEY_DIR? | default %%{disk_headroom.nu_quote cfg.ucan_key_dir})
            let ucan_token_file = ($env.MANTLE_CAS_UCAN_TOKEN_FILE? | default %%{disk_headroom.nu_quote cfg.ucan_token_file})
            let peer_timeout_ms_raw = ($env.MANTLE_CAS_PEER_TIMEOUT_MS? | default %%{disk_headroom.nu_quote peer_timeout_ms_str})
            let peer_timeout_ms = ($peer_timeout_ms_raw | into int)
            let hyperstore_quorum = ($env.MANTLE_CA_HYPERSTORE_QUORUM? | default %%{disk_headroom.nu_quote quorum_str} | into int)
            let unify_blobs_enable = (($env.MANTLE_CA_UNIFY_BLOBS_ENABLE? | default %%{disk_headroom.nu_quote unify_blobs_enable_str}) == "true")
            let backed_dirs_raw = ($env.MANTLE_CA_BACKED_STATE_DIRS_JSON? | default %%{disk_headroom.nu_quote backed_dirs_json})
            let backed_state_dirs = (try { $backed_dirs_raw | from json } catch { [] })
            let model_assets_raw = ($env.MANTLE_CA_MODEL_ASSETS_JSON? | default %%{disk_headroom.nu_quote model_assets_json})
            let ca_model_assets = (try { $model_assets_raw | from json } catch { [] })
            let nu_bin = ($env.MANTLE_CA_NU_BIN? | default %%{disk_headroom.nu_quote cfg.nu_bin})
            let mantle_bin_cfg = ($env.MANTLE_CA_MANTLE_BIN? | default %%{disk_headroom.nu_quote cfg.mantle_bin})
            let mantle_bin = if ($mantle_bin_cfg | path exists) {
              $mantle_bin_cfg
            } else {
              which mantle | get -o 0.path | default $mantle_bin_cfg
            }

            # Ensure UCAN bearer token exists and export MANTLE_CAS_UCAN_TOKEN_FILE & MANTLE_CAS_PEER_TIMEOUT_MS.
            if (not ($ucan_token_file | path exists)) and ("%%{mint_script_path}" | path exists) {
              let _mint = (try { ^$nu_bin --no-config-file "%%{mint_script_path}" | complete } catch { null })
            }
            $env.MANTLE_CAS_UCAN_TOKEN_FILE = $ucan_token_file
            $env.MANTLE_CAS_PEER_TIMEOUT_MS = ($peer_timeout_ms | into string)
            let ucan_verifying_pub = ($ucan_key_dir | path join "ucan-verifying.pub")
            let ucan_enforced = (($ucan_verifying_pub | path exists) and ($ucan_token_file | path exists))

            let state_dir = $unified_state_dir
            let cas_dir = ($state_root | path join "cas")
            let trees_dir = ($state_root | path join "trees")
            let hyperstore_dir = ($state_root | path join "hyperstore")
            let receipts_dir = ($state_root | path join "receipts")
            let roots_dir = ($state_root | path join "roots")

            # 1. Ensure unified 6-layer CA directories and verify local Aspen CAS, Aspen Vault, and onix-creds-agent socket.
            mkdir $state_dir
            mkdir $trees_dir
            mkdir $hyperstore_dir
            mkdir $receipts_dir
            mkdir $roots_dir

            let dirs_ready = (
              ($state_dir | path exists)
              and ($trees_dir | path exists)
              and ($hyperstore_dir | path exists)
              and ($receipts_dir | path exists)
              and ($roots_dir | path exists)
            )

            let cas_health_url = $"($cas_url | str trim --right --char '/')/v1/cas/health"
            let cas_health = (try {
              let body = (http get --max-time 3sec $cas_health_url)
              { healthy: true, url: $cas_health_url, body: $body }
            } catch { |err|
              { healthy: false, url: $cas_health_url, error: ($err.msg? | default "unreachable") }
            })

            let vault_base = ($aspen_vault_url | str trim --right --char '/')
            let vault_health = (try {
              let body = (http get --max-time 3sec $"($vault_base)/v1/health")
              { healthy: true, url: $"($vault_base)/v1/health", body: $body }
            } catch {
              try {
                let body = (http get --max-time 3sec $"($vault_base)/healthz")
                { healthy: true, url: $"($vault_base)/healthz", body: $body }
              } catch { |err|
                { healthy: false, url: $"($vault_base)/v1/health", error: ($err.msg? | default "unreachable") }
              }
            })

            let creds_socket_exists = ($creds_socket | path exists)
            let creds_socket_is_socket = if $creds_socket_exists {
              try { ($creds_socket | path type) == "socket" } catch { false }
            } else {
              false
            }
            let creds_probe = {
              socket_path: $creds_socket
              exists: $creds_socket_exists
              is_socket: $creds_socket_is_socket
              ucan_token_file: $ucan_token_file
              ucan_token_present: ($ucan_token_file | path exists)
              ucan_verifying_key_present: ($ucan_verifying_pub | path exists)
              ucan_enforced: $ucan_enforced
              zero_clan_vars: true
            }

            # 2. Layer 1: `mantle ca-store status` & idempotent `mantle ca-store unify-blobs`
            #    (gracefully tolerating transitional mantle binaries).
            let ca_store_available = (probe-subcommand $mantle_bin ["ca-store", "status"])
            let layer1_ca_store = if $ca_store_available {
              let res = (^$mantle_bin ca-store status --state-dir $state_dir --cas-url $cas_url --json | complete)
              let parsed = if $res.exit_code == 0 {
                try { $res.stdout | from json } catch { null }
              } else {
                null
              }
              {
                available: true
                exit_code: $res.exit_code
                ok: ($res.exit_code == 0)
                report: $parsed
                stderr: ($res.stderr | str trim)
              }
            } else {
              {
                available: false
                exit_code: null
                ok: false
                report: null
                stderr: "mantle ca-store subcommand unavailable on current mantle binary"
              }
            }

            let unify_blobs_available = (probe-subcommand $mantle_bin ["ca-store", "unify-blobs"])
            let layer1_blob_unification = if not $unify_blobs_enable {
              {
                enabled: false
                available: $unify_blobs_available
                exit_code: null
                ok: true
                state_dir: $state_dir
                cas_dir: $cas_dir
                report: null
                stderr: "disabled via unify_blobs_enable=false"
              }
            } else if $unify_blobs_available {
              let res = (^$mantle_bin ca-store unify-blobs --state-dir $state_dir --cas-dir $cas_dir --json | complete)
              let parsed = if $res.exit_code == 0 {
                try { $res.stdout | from json } catch { null }
              } else {
                null
              }
              {
                enabled: true
                available: true
                exit_code: $res.exit_code
                ok: ($res.exit_code == 0)
                state_dir: $state_dir
                cas_dir: $cas_dir
                report: $parsed
                stderr: ($res.stderr | str trim)
              }
            } else {
              {
                enabled: true
                available: false
                exit_code: null
                ok: false
                state_dir: $state_dir
                cas_dir: $cas_dir
                report: null
                stderr: "mantle ca-store unify-blobs subcommand unavailable on current mantle binary"
              }
            }

            # 3. Layer 3: `mantle hyperstore stats` (gracefully tolerating transitional mantle binaries).
            let hyperstore_available = (probe-subcommand $mantle_bin ["hyperstore", "stats"])
            let layer3_hyperstore = if $hyperstore_available {
              let res = (^$mantle_bin hyperstore stats --cas-url $cas_url --json | complete)
              let parsed = if $res.exit_code == 0 {
                try { $res.stdout | from json } catch { null }
              } else {
                null
              }
              {
                available: true
                quorum: $hyperstore_quorum
                exit_code: $res.exit_code
                ok: ($res.exit_code == 0)
                report: $parsed
                stderr: ($res.stderr | str trim)
              }
            } else {
              {
                available: false
                quorum: $hyperstore_quorum
                exit_code: null
                ok: false
                report: null
                stderr: "mantle hyperstore subcommand unavailable on current mantle binary"
              }
            }

            # 4. Layer 4: Append a `sync` receipt to `%{state_root}/receipts/chain.json`.
            let now_ts = (date now)
            let tick_payload_doc = {
              schema: "mantle.ca-plane-sync-payload.v1"
              host_name: $host_name
              host_role: $host_role
              timestamp_utc: ($now_ts | format date "%Y-%m-%dT%H:%M:%SZ")
              state_root: $state_root
              unified_state_dir: $unified_state_dir
              ucan_enforced: $ucan_enforced
              hyperstore_quorum: $hyperstore_quorum
              dirs_ready: $dirs_ready
              cas_healthy: $cas_health.healthy
              aspen_vault_healthy: $vault_health.healthy
              creds_socket_present: $creds_socket_exists
              ca_store_available: $ca_store_available
              ca_store_ok: $layer1_ca_store.ok
              hyperstore_available: $hyperstore_available
              hyperstore_ok: $layer3_hyperstore.ok
            }
            let tick_payload_raw = ($tick_payload_doc | to json --raw)
            let tick_payload_digest = (compute-snapshot-digest $tick_payload_raw)
            let payload_file = ($receipts_dir | path join "sync-payload-latest.json")
            write-atomic-json $payload_file (($tick_payload_doc | to json --indent 2) + "\n")

            let chain_file = ($receipts_dir | path join "chain.json")
            let receipt_available = (probe-subcommand $mantle_bin ["receipt", "append"])
            let layer4_receipt = if $receipt_available and $cas_health.healthy {
              let res = (^$mantle_bin receipt append --kind sync --host $host_name --payload-file $payload_file --chain-file $chain_file --cas-url $cas_url --json | complete)
              let parsed = if $res.exit_code == 0 {
                try { $res.stdout | from json } catch { null }
              } else {
                null
              }
              let head_candidate = if $parsed != null {
                normalize-hex64 ($parsed | get -o node_digest | default ($parsed | get -o head_digest | default ($parsed | get -o digest | default null)))
              } else {
                null
              }
              {
                available: true
                attempted: true
                exit_code: $res.exit_code
                ok: ($res.exit_code == 0)
                chain_file: $chain_file
                head_digest: $head_candidate
                report: $parsed
                stderr: ($res.stderr | str trim)
              }
            } else {
              {
                available: $receipt_available
                attempted: false
                exit_code: null
                ok: false
                chain_file: $chain_file
                head_digest: null
                report: null
                stderr: (if not $receipt_available { "mantle receipt subcommand unavailable on current mantle binary" } else { "local Aspen CAS health probe failed; skipped receipt append" })
              }
            }

            # 5. Layer 5: Advance & replicate ALL 7 canonical control-plane CA roots:
            #    receipt-chain-head, lattice-store-root, pathinfo-root, tree-main-kiln,
            #    tree-main-onix-core, app-state-root, model-assets-root.
            let chain_existing_head = if ($chain_file | path exists) {
              try {
                let c = (open $chain_file)
                normalize-hex64 ($c | get -o head_digest | default ($c | get -o node_digest | default null))
              } catch { null }
            } else {
              null
            }
            let resolved_head = if (is-hex64 $layer4_receipt.head_digest) {
              $layer4_receipt.head_digest
            } else if (is-hex64 $chain_existing_head) {
              $chain_existing_head
            } else if (is-hex64 $tick_payload_digest.blake3) {
              $tick_payload_digest.blake3
            } else {
              null
            }

            let root_available = ((probe-subcommand $mantle_bin ["root", "set"]) and (probe-subcommand $mantle_bin ["root", "sync"]))
            let tree_available = (probe-subcommand $mantle_bin ["tree", "snapshot"])

            # 5a. receipt-chain-head
            let layer5_roots = if $root_available and $cas_health.healthy and (is-hex64 $resolved_head) {
              let r_res = (set-and-sync-root $mantle_bin "receipt-chain-head" $resolved_head $host_name $cas_url $peers_file)
              {
                available: true
                attempted: true
                root_name: "receipt-chain-head"
                root_blake3: $resolved_head
                set_exit_code: $r_res.set_exit_code
                set_ok: $r_res.set_ok
                set_stderr: $r_res.set_stderr
                sync_exit_code: $r_res.sync_exit_code
                sync_ok: $r_res.sync_ok
                sync_stderr: $r_res.sync_stderr
              }
            } else {
              {
                available: $root_available
                attempted: false
                root_name: "receipt-chain-head"
                root_blake3: $resolved_head
                set_exit_code: null
                set_ok: false
                set_stderr: (if not $root_available { "mantle root subcommand unavailable on current mantle binary" } else if not $cas_health.healthy { "local Aspen CAS unhealthy" } else { "no 64-hex receipt-chain-head digest available" })
                sync_exit_code: null
                sync_ok: false
                sync_stderr: ""
              }
            }

            # 5b. lattice-store-root (from /var/lib/mantle-ratchet/lattice-data or peer sync)
            let lattice_data_dir = "/var/lib/mantle-ratchet/lattice-data"
            let lattice_root_status = if $root_available and $tree_available and $cas_health.healthy and ($lattice_data_dir | path exists) {
              let snap = (snapshot-dir-to-cas $mantle_bin $lattice_data_dir $cas_url)
              if $snap.ok {
                set-and-sync-root $mantle_bin "lattice-store-root" $snap.root_blake3 $host_name $cas_url $peers_file
              } else {
                { root_name: "lattice-store-root", root_blake3: null, set_ok: false, sync_ok: false, stderr: $snap.stderr }
              }
            } else if $root_available and $cas_health.healthy {
              sync-existing-root $mantle_bin "lattice-store-root" $cas_url $peers_file
            } else {
              { root_name: "lattice-store-root", root_blake3: null, set_ok: false, sync_ok: false, stderr: "lattice-data absent or CAS/subcommands unavailable" }
            }

            # 5c. pathinfo-root (from mantle-store-manifest.json + unified state summary)
            let mantle_store_present = (
              ($mantle_store_dir | path exists)
              and ((try { $mantle_store_dir | path type } catch { "" }) == "dir")
            )
            let mantle_store_entry_count = if $mantle_store_present {
              try { ls $mantle_store_dir | length } catch { 0 }
            } else {
              0
            }
            let mantle_store_manifest_path = ($state_root | path join "mantle-store-manifest.json")
            let mantle_store_manifest_present = ($mantle_store_manifest_path | path exists)
            let mantle_store_manifest_doc = if $mantle_store_manifest_present {
              try { open --raw $mantle_store_manifest_path | from json } catch { null }
            } else {
              null
            }
            let mantle_store_zero_nix_elf_verified = if $mantle_store_manifest_doc != null {
              ($mantle_store_manifest_doc | get -o zero_nix_elf_verified | default false) == true
            } else {
              false
            }
            let mantle_store_status = {
              dir: $mantle_store_dir
              present: $mantle_store_present
              entry_count: $mantle_store_entry_count
              manifest_present: $mantle_store_manifest_present
              zero_nix_elf_verified: $mantle_store_zero_nix_elf_verified
            }

            let pathinfo_snap_dir = ($roots_dir | path join "pathinfo-snapshot")
            mkdir $pathinfo_snap_dir
            let pathinfo_summary = {
              schema: "mantle.pathinfo-root-summary.v1"
              host_name: $host_name
              unified_state_dir: $unified_state_dir
              mantle_store: $mantle_store_status
              manifest: $mantle_store_manifest_doc
            }
            write-atomic-json ($pathinfo_snap_dir | path join "pathinfo-summary.json") (($pathinfo_summary | to json --indent 2) + "\n")
            let pathinfo_root_status = if $root_available and $tree_available and $cas_health.healthy {
              let snap = (snapshot-dir-to-cas $mantle_bin $pathinfo_snap_dir $cas_url)
              if $snap.ok {
                set-and-sync-root $mantle_bin "pathinfo-root" $snap.root_blake3 $host_name $cas_url $peers_file
              } else {
                { root_name: "pathinfo-root", root_blake3: null, set_ok: false, sync_ok: false, stderr: $snap.stderr }
              }
            } else {
              { root_name: "pathinfo-root", root_blake3: null, set_ok: false, sync_ok: false, stderr: "CAS or subcommands unavailable" }
            }

            # 5d. Sync tree-main-kiln & tree-main-onix-core control-plane roots from peers
            let tree_kiln_status = if $root_available and $cas_health.healthy {
              sync-existing-root $mantle_bin "tree-main-kiln" $cas_url $peers_file
            } else {
              { root_name: "tree-main-kiln", root_blake3: null, present: false, sync_ok: false }
            }
            let tree_onix_core_status = if $root_available and $cas_health.healthy {
              sync-existing-root $mantle_bin "tree-main-onix-core" $cas_url $peers_file
            } else {
              { root_name: "tree-main-onix-core", root_blake3: null, present: false, sync_ok: false }
            }

            # 5e. Item 7: Snapshot any existing ca_backed_state_dirs into app-state-root + Merkle receipt.
            mut app_state_entries = []
            if $tree_available and $cas_health.healthy and ($backed_state_dirs | is-not-empty) {
              for bdir in $backed_state_dirs {
                let d = ($bdir | into string)
                if ($d | path exists) and ((try { $d | path type } catch { "" }) == "dir") {
                  let snap = (snapshot-dir-to-cas $mantle_bin $d $cas_url)
                  $app_state_entries = ($app_state_entries | append {
                    path: $d
                    present: true
                    ok: $snap.ok
                    tree_root: $snap.root_blake3
                    uri: $snap.uri
                    stderr: $snap.stderr
                  })
                } else {
                  $app_state_entries = ($app_state_entries | append {
                    path: $d
                    present: false
                    ok: false
                    tree_root: null
                    uri: null
                    stderr: "directory absent on host"
                  })
                }
              }
            }
            let app_state_root = if ($app_state_entries | is-not-empty) and $root_available and $tree_available and $cas_health.healthy {
              let app_snap_dir = ($roots_dir | path join "app-state-snapshot")
              mkdir $app_snap_dir
              let app_manifest_file = ($app_snap_dir | path join "app-state-manifest.json")
              let app_manifest = {
                schema: "mantle.app-state-root.v1"
                host_name: $host_name
                directories: $app_state_entries
              }
              write-atomic-json $app_manifest_file (($app_manifest | to json --indent 2) + "\n")
              let snap = (snapshot-dir-to-cas $mantle_bin $app_snap_dir $cas_url)
              let root_res = if $snap.ok {
                set-and-sync-root $mantle_bin "app-state-root" $snap.root_blake3 $host_name $cas_url $peers_file
              } else {
                { root_name: "app-state-root", root_blake3: null, set_ok: false, sync_ok: false, stderr: $snap.stderr }
              }
              let app_receipt_ok = if $receipt_available and $snap.ok {
                let r = (^$mantle_bin receipt append --kind sync --summary "app-state-root" --host $host_name --payload-file $app_manifest_file --chain-file $chain_file --cas-url $cas_url --json | complete)
                $r.exit_code == 0
              } else {
                false
              }
              {
                configured_dirs: $backed_state_dirs
                root_name: "app-state-root"
                root_blake3: $snap.root_blake3
                uri: $snap.uri
                entries: $app_state_entries
                root_sync: $root_res
                receipt_appended: $app_receipt_ok
              }
            } else if $root_available and $cas_health.healthy {
              let synced = (sync-existing-root $mantle_bin "app-state-root" $cas_url $peers_file)
              {
                configured_dirs: $backed_state_dirs
                root_name: "app-state-root"
                root_blake3: $synced.root_blake3
                uri: (if $synced.root_blake3 != null { $"tree://($synced.root_blake3)" } else { null })
                entries: $app_state_entries
                root_sync: $synced
                receipt_appended: false
              }
            } else {
              {
                configured_dirs: $backed_state_dirs
                root_name: "app-state-root"
                root_blake3: null
                uri: null
                entries: $app_state_entries
                root_sync: null
                receipt_appended: false
              }
            }

            # 5f. Layer 10: Index any present ca_model_assets into model-assets-root + Merkle receipt.
            # Uses lightweight mtime+size stamp (/var/lib/kiln-mantle/roots/model-assets-stamp.json)
            # and --hardlink-cas-dir /var/lib/kiln-mantle/cas so unchanged multi-GB assets skip in <10ms.
            let sync_dir_available = (probe-subcommand $mantle_bin ["ca-store", "sync-dir"])
            let put_large_available = (probe-subcommand $mantle_bin ["ca-store", "put-large"])
            let model_stamp_path = ($roots_dir | path join "model-assets-stamp.json")
            let prev_model_stamp = if ($model_stamp_path | path exists) {
              try { open --raw $model_stamp_path | from json } catch { {} }
            } else {
              {}
            }
            let prev_stamp_assets = ($prev_model_stamp | get -o assets | default {})
            mut next_stamp_assets = {}
            mut model_stamp_dirty = false
            mut model_asset_entries = []
            if ($ca_model_assets | is-not-empty) {
              for asset in $ca_model_assets {
                let aname = ($asset | get -o name | default "" | into string)
                let spath = ($asset | get -o source_path | default "" | into string)
                let cbytes = ($asset | get -o chunk_bytes | default 4194304 | into int)
                let rname = ($asset | get -o root_name | default "model-assets-root" | into string)
                if ($spath | path exists) {
                  let resolved_path = (try { $spath | path expand } catch { $spath })
                  let stype = (try { $resolved_path | path type } catch { "unknown" })
                  let file_sigs = if $stype == "dir" {
                    let children = (try { ls -a $resolved_path } catch { [] })
                    $children
                    | where { |e| ($e.type == "file") or (($e.type == "symlink") and ((try { $e.name | path expand | path type } catch { "" }) == "file")) }
                    | each { |e|
                        let target = if $e.type == "symlink" { try { $e.name | path expand } catch { $e.name } } else { $e.name }
                        let meta = (try { ls -l $target | get 0 } catch { null })
                        let fsz = if $meta != null { try { $meta.size | into int } catch { 0 } } else { 0 }
                        let fmtime = if $meta != null { try { $meta.modified | into int } catch { 0 } } else { 0 }
                        {
                          path: $target
                          name: ($e.name | path basename)
                          size: $fsz
                          mtime: $fmtime
                        }
                      }
                    | sort-by name
                  } else if $stype == "file" {
                    let meta = (try { ls -l $resolved_path | get 0 } catch { null })
                    let fsz = if $meta != null { try { $meta.size | into int } catch { 0 } } else { 0 }
                    let fmtime = if $meta != null { try { $meta.modified | into int } catch { 0 } } else { 0 }
                    [
                      {
                        path: $resolved_path
                        name: ($resolved_path | path basename)
                        size: $fsz
                        mtime: $fmtime
                      }
                    ]
                  } else {
                    []
                  }
                  let fcount = ($file_sigs | length)
                  let tbytes = if $fcount > 0 { try { $file_sigs | get size | math sum } catch { 0 } } else { 0 }
                  let stats = { file_count: $fcount, total_bytes: $tbytes }
                  let fingerprint = ($file_sigs | select name size mtime | to json --raw)
                  let prev_entry = ($prev_stamp_assets | get -o $aname | default null)
                  let prev_digest = if $prev_entry != null {
                    normalize-hex64 ($prev_entry | get -o cas_digest | default null)
                  } else {
                    null
                  }
                  let stamp_hit = (
                    ($prev_entry != null)
                    and (($prev_entry | get -o fingerprint | default "") == $fingerprint)
                    and ($prev_digest != null)
                  )
                  mut asset_cas_digest: any = null
                  mut asset_sync_mode = "manifest-indexed"
                  mut next_file_digests = {}
                  if $stamp_hit {
                    $asset_cas_digest = $prev_digest
                    $asset_sync_mode = "stamp-cached"
                    $next_stamp_assets = ($next_stamp_assets | upsert $aname $prev_entry)
                  } else if $cas_health.healthy and ($stats.total_bytes > 0) {
                    if ($stype == "file") and $put_large_available {
                      let pres = (^$mantle_bin ca-store put-large $resolved_path --cas-url $cas_url --chunk-bytes ($cbytes | into string) --hardlink-cas-dir $cas_dir --json | complete)
                      if $pres.exit_code == 0 {
                        let pp = (try { $pres.stdout | from json } catch { null })
                        if $pp != null {
                          $asset_cas_digest = (normalize-hex64 ($pp | get -o manifest_digest | default ($pp | get -o file_blake3 | default null)))
                          $asset_sync_mode = "ca-store-put-large"
                        }
                      }
                    } else if ($stype == "dir") and ($stats.total_bytes <= 67108864) and $sync_dir_available {
                      let sres = (^$mantle_bin ca-store sync-dir $resolved_path --cas-url $cas_url --json | complete)
                      if $sres.exit_code == 0 {
                        let sp = (try { $sres.stdout | from json } catch { null })
                        if $sp != null {
                          $asset_cas_digest = (normalize-hex64 ($sp | get -o manifest_digest | default ($sp | get -o digest | default null)))
                          $asset_sync_mode = "ca-store-sync-dir"
                        }
                      }
                    } else if ($stype == "dir") and $put_large_available and ($file_sigs | is-not-empty) {
                      let prev_fdigests = if $prev_entry != null {
                        $prev_entry | get -o file_digests | default {}
                      } else {
                        {}
                      }
                      mut indexed_files = []
                      mut all_ok = true
                      for fsig in $file_sigs {
                        let pf = ($prev_fdigests | get -o $fsig.name | default null)
                        let pf_hex = if $pf != null { normalize-hex64 ($pf | get -o cas_digest | default null) } else { null }
                        let pf_hit = (
                          ($pf != null)
                          and (($pf | get -o size | default (-1)) == $fsig.size)
                          and (($pf | get -o mtime | default (-1)) == $fsig.mtime)
                          and ($pf_hex != null)
                        )
                        if $pf_hit {
                          $next_file_digests = ($next_file_digests | upsert $fsig.name $pf)
                          $indexed_files = ($indexed_files | append { name: $fsig.name, size: $fsig.size, cas_digest: $pf_hex })
                        } else {
                          let pres = (^$mantle_bin ca-store put-large $fsig.path --cas-url $cas_url --chunk-bytes ($cbytes | into string) --hardlink-cas-dir $cas_dir --json | complete)
                          let pp = if $pres.exit_code == 0 { try { $pres.stdout | from json } catch { null } } else { null }
                          let fhex = if $pp != null {
                            normalize-hex64 ($pp | get -o manifest_digest | default ($pp | get -o file_blake3 | default null))
                          } else {
                            null
                          }
                          if $fhex != null {
                            $next_file_digests = ($next_file_digests | upsert $fsig.name {
                              size: $fsig.size
                              mtime: $fsig.mtime
                              cas_digest: $fhex
                            })
                            $indexed_files = ($indexed_files | append { name: $fsig.name, size: $fsig.size, cas_digest: $fhex })
                          } else {
                            $all_ok = false
                          }
                        }
                      }
                      if $all_ok and ($indexed_files | is-not-empty) {
                        if ($indexed_files | length) == 1 {
                          $asset_cas_digest = ($indexed_files | get 0.cas_digest)
                        } else {
                          let dir_digest = (compute-snapshot-digest ($indexed_files | to json --raw))
                          $asset_cas_digest = (normalize-hex64 ($dir_digest.blake3 | default ($dir_digest.digest | str replace -r '^sha256:' '')))
                        }
                        $asset_sync_mode = "ca-store-put-large-dir"
                      }
                    }
                    if $asset_cas_digest != null {
                      $next_stamp_assets = ($next_stamp_assets | upsert $aname {
                        name: $aname
                        source_path: $spath
                        entry_type: $stype
                        file_count: $stats.file_count
                        total_bytes: $stats.total_bytes
                        fingerprint: $fingerprint
                        cas_digest: $asset_cas_digest
                        sync_mode: $asset_sync_mode
                        file_digests: $next_file_digests
                        indexed_at_utc: ($now_ts | format date "%Y-%m-%dT%H:%M:%SZ")
                      })
                      $model_stamp_dirty = true
                    }
                  }
                  $model_asset_entries = ($model_asset_entries | append {
                    name: $aname
                    source_path: $spath
                    chunk_bytes: $cbytes
                    root_name: $rname
                    present: true
                    entry_type: $stype
                    file_count: $stats.file_count
                    total_bytes: $stats.total_bytes
                    sync_mode: $asset_sync_mode
                    cas_digest: $asset_cas_digest
                  })
                } else {
                  $model_asset_entries = ($model_asset_entries | append {
                    name: $aname
                    source_path: $spath
                    chunk_bytes: $cbytes
                    root_name: $rname
                    present: false
                    entry_type: "absent"
                    file_count: 0
                    total_bytes: 0
                    sync_mode: "absent"
                    cas_digest: null
                  })
                }
              }
            }
            if $model_stamp_dirty {
              let stamp_doc = {
                schema: "mantle.model-assets-stamp.v1"
                host_name: $host_name
                cas_dir: $cas_dir
                assets: $next_stamp_assets
              }
              write-atomic-json $model_stamp_path (($stamp_doc | to json --indent 2) + "\n")
            }
            let model_assets_root = if ($model_asset_entries | is-not-empty) and $root_available and $tree_available and $cas_health.healthy {
              let model_snap_dir = ($roots_dir | path join "model-assets-snapshot")
              mkdir $model_snap_dir
              let model_manifest_file = ($model_snap_dir | path join "model-assets-manifest.json")
              let model_manifest = {
                schema: "mantle.model-assets-root.v1"
                host_name: $host_name
                assets: $model_asset_entries
              }
              write-atomic-json $model_manifest_file (($model_manifest | to json --indent 2) + "\n")
              let snap = (snapshot-dir-to-cas $mantle_bin $model_snap_dir $cas_url)
              let root_res = if $snap.ok {
                set-and-sync-root $mantle_bin "model-assets-root" $snap.root_blake3 $host_name $cas_url $peers_file
              } else {
                { root_name: "model-assets-root", root_blake3: null, set_ok: false, sync_ok: false, stderr: $snap.stderr }
              }
              let model_receipt_ok = if $receipt_available and $snap.ok {
                let r = (^$mantle_bin receipt append --kind sync --summary "model-assets-root" --host $host_name --payload-file $model_manifest_file --chain-file $chain_file --cas-url $cas_url --json | complete)
                $r.exit_code == 0
              } else {
                false
              }
              {
                configured_assets: $ca_model_assets
                root_name: "model-assets-root"
                root_blake3: $snap.root_blake3
                uri: $snap.uri
                entries: $model_asset_entries
                root_sync: $root_res
                receipt_appended: $model_receipt_ok
              }
            } else if $root_available and $cas_health.healthy {
              let synced = (sync-existing-root $mantle_bin "model-assets-root" $cas_url $peers_file)
              {
                configured_assets: $ca_model_assets
                root_name: "model-assets-root"
                root_blake3: $synced.root_blake3
                uri: (if $synced.root_blake3 != null { $"tree://($synced.root_blake3)" } else { null })
                entries: $model_asset_entries
                root_sync: $synced
                receipt_appended: false
              }
            } else {
              {
                configured_assets: $ca_model_assets
                root_name: "model-assets-root"
                root_blake3: null
                uri: null
                entries: $model_asset_entries
                root_sync: null
                receipt_appended: false
              }
            }

            let replicated_roots_status = {
              "receipt-chain-head": $layer5_roots
              "lattice-store-root": $lattice_root_status
              "pathinfo-root": $pathinfo_root_status
              "tree-main-kiln": $tree_kiln_status
              "tree-main-onix-core": $tree_onix_core_status
              "app-state-root": $app_state_root.root_sync
              "model-assets-root": $model_assets_root.root_sync
            }

            # 6. Atomically write `%{state_root}/receipts/ca-plane-status.json` with BLAKE3 digest.
            let finished = (date now)
            let epoch_secs = ($finished | format date "%s" | into int)
            let timestamp_utc = ($finished | format date "%Y-%m-%dT%H:%M:%SZ")
            let elapsed_ms = ((($finished - $t0) / 1ms) | math round --precision 2)

            let status_body = {
              schema: "mantle.ca-plane-status.v1"
              host_name: $host_name
              host_role: $host_role
              timestamp_utc: $timestamp_utc
              epoch_secs: $epoch_secs
              elapsed_ms: $elapsed_ms
              state_root: $state_root
              unified_state_dir: $unified_state_dir
              ucan_enforced: $ucan_enforced
              hyperstore_quorum: $hyperstore_quorum
              peer_timeout_ms: $peer_timeout_ms
              cas_url: $cas_url
              peers_file: $peers_file
              aspen_vault_url: $aspen_vault_url
              creds_socket: $creds_socket
              mantle_bin: $mantle_bin
              dirs_ready: $dirs_ready
              directories: {
                state: $state_dir
                trees: $trees_dir
                hyperstore: $hyperstore_dir
                receipts: $receipts_dir
                roots: $roots_dir
              }
              mantle_store: $mantle_store_status
              cas_health: $cas_health
              aspen_vault: $vault_health
              layer1_store_overlay: $layer1_ca_store
              layer1_blob_unification: $layer1_blob_unification
              layer2_tree_cache: {
                dir: $trees_dir
                present: ($trees_dir | path exists)
              }
              layer3_hyperstore: $layer3_hyperstore
              layer4_receipts: $layer4_receipt
              layer5_roots: $layer5_roots
              replicated_roots_status: $replicated_roots_status
              app_state_root: $app_state_root
              model_assets_root: $model_assets_root
              layer6_creds: $creds_probe
              zero_clan_vars: true
            }

            let canonical_status = ($status_body | to json --raw)
            let status_digest = (compute-snapshot-digest $canonical_status)
            let status_doc = ($status_body | merge {
              status_digest_algorithm: $status_digest.algorithm
              status_blake3: $status_digest.blake3
              status_digest: $status_digest.digest
            })
            let status_path = ($receipts_dir | path join "ca-plane-status.json")
            write-atomic-json $status_path (($status_doc | to json --indent 2) + "\n")
          }
        "%%
      in
      let tmpfiles_list = [
        "d %{cfg.mantle_store_dir} 0755 root root -",
        "d! %{cfg.lazy_mount_dir} 0755 %{cfg.user} %{cfg.group} -",
        "d %{cfg.state_root} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_state} 0755 %{cfg.user} %{cfg.group} -",
        "d %{cfg.ucan_key_dir} 0700 %{cfg.user} %{cfg.group} -",
        "d %{ucan_token_dir} 0700 %{cfg.user} %{cfg.group} -",
        "d %{dir_trees} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_hyperstore} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_receipts} 0755 %{cfg.user} %{cfg.group} -",
        "d %{dir_roots} 0755 %{cfg.user} %{cfg.group} -",
      ]
      in
      let lazy_store_units =
        if eff_lazy_store_enable then
          {
            "mantle-lazy-store.service" = {
              sections = {
                Unit = {
                  Description = "OnixOS FUSE3 lazy Mantle store mount (%{cfg.lazy_mount_dir})",
                  After = ["local-fs.target", "mantle-cas-http.service"],
                  Wants = ["mantle-cas-http.service"],
                  ConditionPathExists = "/dev/fuse",
                  StartLimitBurst = "3",
                  StartLimitIntervalSec = "300",
                },
                Service = {
                  Type = "simple",
                  User = cfg.user,
                  Group = cfg.group,
                  Environment = [
                    "MANTLE_CA_STATE_ROOT=%{cfg.state_root}",
                    "MANTLE_CA_UNIFIED_STATE_DIR=%{dir_state}",
                    "MANTLE_CA_STORE_DIR=%{cfg.mantle_store_dir}",
                    "MANTLE_CA_LAZY_MOUNT_DIR=%{cfg.lazy_mount_dir}",
                    "MANTLE_CA_CAS_URL=%{cfg.cas_url}",
                    "MANTLE_CAS_PEER_TIMEOUT_MS=%{peer_timeout_ms_str}",
                    "MANTLE_CA_LAZY_ROOTS_ETC=%{lazy_roots_etc_path}",
                    "MANTLE_CA_MANTLE_BIN=%{cfg.mantle_bin}",
                    "PATH=/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin",
                  ],
                  ExecStartPre = "+%{cfg.nu_bin} --no-config-file -c \"try { ^fusermount3 -u %{cfg.lazy_mount_dir} } catch {}; try { ^umount -l %{cfg.lazy_mount_dir} } catch {}; mkdir %{cfg.lazy_mount_dir}; ^chown %{cfg.user}:%{cfg.group} %{cfg.lazy_mount_dir}\"",
                  ExecStart = "%{cfg.nu_bin} --no-config-file %{lazy_script_path}",
                  ExecStopPost = "-/run/wrappers/bin/fusermount3 -uz %{cfg.lazy_mount_dir}",
                  Restart = "on-failure",
                  RestartSec = "10",
                  TimeoutStopSec = "30",
                  KillSignal = "SIGTERM",
                  MountFlags = "shared",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      std.seq _validated {
        output.host = {
          packages = [p."mantle-bin", p.nushell],
          tmpfiles = tmpfiles_list,
          files = {
            "mantle-ca/ca-plane.json" = {
              text = ca_plane_json,
              mode = "0644",
            },
            "mantle-ca/ucan-policy.json" = {
              text = ucan_policy_json,
              mode = "0644",
            },
            "mantle-ca/lazy-store-roots.json" = {
              text = lazy_store_roots_json,
              mode = "0644",
            },
            "mantle-ca/run-ca-sync.nu" = {
              text = run_ca_sync_nu,
              mode = "0755",
            },
            "mantle-ca/mint-ucan-token.nu" = {
              text = mint_ucan_token_nu,
              mode = "0755",
            },
            "mantle-ca/launch-lazy-store.nu" = {
              text = launch_lazy_store_nu,
              mode = "0755",
            },
            "mantle-ca/exec-mantle.nu" = {
              text = exec_mantle_nu,
              mode = "0755",
            },
          },
          units =
            {
              "mantle-ca-ucan-mint.service" = {
                sections = {
                  Unit = {
                    Description = "OnixOS Ed25519 UCAN token minter for Distributed CA Store writes",
                    After = ["local-fs.target", "mantle-cas-http.service"],
                    Before = ["mantle-ca-sync.service"],
                    ConditionPathExists = "!/etc/initrd-release",
                    StartLimitBurst = "5",
                    StartLimitIntervalSec = "300",
                  },
                  Service = {
                    Type = "oneshot",
                    User = cfg.user,
                    Group = cfg.group,
                    RuntimeDirectory = "mantle-ca",
                    RuntimeDirectoryMode = "0700",
                    RuntimeDirectoryPreserve = "yes",
                    Environment = [
                      "MANTLE_CA_HOST_NAME=%{cfg.host_name}",
                      "MANTLE_CA_UCAN_KEY_DIR=%{cfg.ucan_key_dir}",
                      "MANTLE_CAS_UCAN_TOKEN_FILE=%{cfg.ucan_token_file}",
                      "MANTLE_CA_MANTLE_BIN=%{cfg.mantle_bin}",
                      "PATH=/run/current-system/sw/bin:/usr/bin:/bin",
                    ],
                    ExecStart = "%{cfg.nu_bin} --no-config-file %{mint_script_path}",
                    TimeoutStartSec = "60",
                    UMask = "0077",
                    PrivateTmp = "true",
                    NoNewPrivileges = "true",
                    ProtectSystem = "strict",
                    ProtectHome = "true",
                    ProtectKernelTunables = "true",
                    ProtectKernelModules = "true",
                    ProtectControlGroups = "true",
                    RestrictSUIDSGID = "true",
                    LockPersonality = "true",
                    InaccessiblePaths = ["/run/secrets"],
                    ReadWritePaths = [cfg.state_root, "-%{ucan_token_dir}"],
                  },
                },
              },
              "mantle-ca-ucan-mint.timer" = {
                sections = {
                  Unit = {
                    Description = "OnixOS periodic Ed25519 UCAN token rotation timer (30min)",
                    ConditionPathExists = "!/etc/initrd-release",
                  },
                  Timer = {
                    OnBootSec = "15s",
                    OnUnitActiveSec = "30min",
                    Persistent = "true",
                    Unit = "mantle-ca-ucan-mint.service",
                  },
                },
                wanted_by = ["timers.target"],
              },
              "mantle-ca-sync.service" = {
                sections = {
                  Unit = {
                    Description = "OnixOS 6-layer Distributed CA Store plane convergence tick (%{cfg.host_role})",
                    After = [
                      "network-online.target",
                      "mantle-cas-http.service",
                      "mantle-ca-ucan-mint.service",
                      "aspen-vault.service",
                      "onix-creds-agent.socket",
                    ],
                    Wants = [
                      "network-online.target",
                      "mantle-cas-http.service",
                      "mantle-ca-ucan-mint.service",
                      "aspen-vault.service",
                      "onix-creds-agent.socket",
                    ],
                    ConditionPathExists = "!/etc/initrd-release",
                    StartLimitBurst = "5",
                    StartLimitIntervalSec = "300",
                  },
                  Service = {
                    Type = "oneshot",
                    User = cfg.user,
                    Group = cfg.group,
                    Environment = [
                      "MANTLE_CA_HOST_NAME=%{cfg.host_name}",
                      "MANTLE_CA_HOST_ROLE=%{cfg.host_role}",
                      "MANTLE_CA_STATE_ROOT=%{cfg.state_root}",
                      "MANTLE_CA_UNIFIED_STATE_DIR=%{dir_state}",
                      "MANTLE_CA_STORE_DIR=%{cfg.mantle_store_dir}",
                      "MANTLE_CA_CAS_URL=%{cfg.cas_url}",
                      "MANTLE_CA_PEERS_FILE=%{cfg.peers_file}",
                      "MANTLE_CA_CREDS_SOCKET=%{cfg.creds_socket}",
                      "MANTLE_CA_ASPEN_VAULT_URL=%{cfg.aspen_vault_url}",
                      "MANTLE_CA_UCAN_KEY_DIR=%{cfg.ucan_key_dir}",
                      "MANTLE_CAS_UCAN_TOKEN_FILE=%{cfg.ucan_token_file}",
                      "MANTLE_CAS_PEER_TIMEOUT_MS=%{peer_timeout_ms_str}",
                      "MANTLE_CA_HYPERSTORE_QUORUM=%{quorum_str}",
                      "MANTLE_CA_UNIFY_BLOBS_ENABLE=%{unify_blobs_enable_str}",
                      "MANTLE_CA_BACKED_STATE_DIRS_JSON=%{backed_dirs_json}",
                      "MANTLE_CA_MODEL_ASSETS_JSON=%{model_assets_json}",
                      "MANTLE_CA_MANTLE_BIN=%{cfg.mantle_bin}",
                      "MANTLE_CA_NU_BIN=%{cfg.nu_bin}",
                      "PATH=/run/current-system/sw/bin:/usr/bin:/bin",
                    ],
                    ExecStart = "%{cfg.nu_bin} --no-config-file %{sync_script_path}",
                    TimeoutStartSec = timeout_str,
                    UMask = "0027",
                    PrivateTmp = "true",
                    NoNewPrivileges = "true",
                    ProtectSystem = "strict",
                    ProtectHome = "true",
                    ProtectKernelTunables = "true",
                    ProtectKernelModules = "true",
                    ProtectControlGroups = "true",
                    RestrictSUIDSGID = "true",
                    LockPersonality = "true",
                    InaccessiblePaths = ["/run/secrets"],
                    ReadWritePaths = [cfg.state_root, "-%{ucan_token_dir}"],
                  },
                },
              },
              "mantle-ca-sync.timer" = {
                sections = {
                  Unit = {
                    Description = "OnixOS 6-layer Distributed CA Store plane convergence timer (%{cfg.host_role})",
                    ConditionPathExists = "!/etc/initrd-release",
                  },
                  Timer = {
                    OnBootSec = cfg.on_boot_sec,
                    OnUnitActiveSec = cfg.sync_interval,
                    RandomizedDelaySec = cfg.randomized_delay_sec,
                    Persistent = "true",
                    Unit = "mantle-ca-sync.service",
                  },
                },
                wanted_by = ["timers.target"],
              },
            }
            & lazy_store_units,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        "mantle-bin" = "/nix/store/00000000000000000000000000000000-mantle-bin",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run_raw = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "mantle-ca-plane",
              role_name = 'host,
              instance_name = "mantle-ca-plane",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output
      in
      let primary_out = run_raw "aspen2" { host_name | force = "aspen2", host_role | force = "primary", randomized_delay_sec | force = "10s" } in
      let failover_out =
        run_raw
          "aspen3"
          {
            host_name | force = "aspen3",
            host_role | force = "failover",
            randomized_delay_sec | force = "90s",
          }
      in
      let disabled_out =
        run_raw
          "aspen3"
          {
            host_name | force = "aspen3",
            host_role | force = "failover",
            lazy_store_enable | force = false,
            unify_blobs_enable | force = false,
          }
      in
      let primary = primary_out.host | onix.host.HostOutput in
      let failover = failover_out.host | onix.host.HostOutput in
      let disabled = disabled_out.host | onix.host.HostOutput in
      let disabled_ca_plane = std.deserialize 'Json disabled.files."mantle-ca/ca-plane.json".text in
      let disabled_svc = disabled.units."mantle-ca-sync.service".sections.Service in
      let primary_unit = primary.units."mantle-ca-sync.service".sections.Unit in
      let primary_svc = primary.units."mantle-ca-sync.service".sections.Service in
      let primary_timer = primary.units."mantle-ca-sync.timer".sections.Timer in
      let failover_svc = failover.units."mantle-ca-sync.service".sections.Service in
      let failover_timer = failover.units."mantle-ca-sync.timer".sections.Timer in
      let ca_plane = std.deserialize 'Json primary.files."mantle-ca/ca-plane.json".text in
      let failover_ca_plane = std.deserialize 'Json failover.files."mantle-ca/ca-plane.json".text in
      let ucan_policy = std.deserialize 'Json primary.files."mantle-ca/ucan-policy.json".text in
      let lazy_roots_doc = std.deserialize 'Json primary.files."mantle-ca/lazy-store-roots.json".text in
      let sync_script = primary.files."mantle-ca/run-ca-sync.nu".text in
      let mint_script = primary.files."mantle-ca/mint-ucan-token.nu".text in
      let lazy_script = primary.files."mantle-ca/launch-lazy-store.nu".text in
      let exec_mantle_script = primary.files."mantle-ca/exec-mantle.nu".text in
      let mint_unit = primary.units."mantle-ca-ucan-mint.service".sections.Unit in
      let mint_svc = primary.units."mantle-ca-ucan-mint.service".sections.Service in
      let mint_timer = primary.units."mantle-ca-ucan-mint.timer".sections.Timer in
      let lazy_unit = primary.units."mantle-lazy-store.service".sections.Unit in
      let lazy_svc = primary.units."mantle-lazy-store.service".sections.Service in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # JSON-serializable defaults, zero-Nix package list, and zero Clan vars
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        primary.packages == [
          "/nix/store/00000000000000000000000000000000-mantle-bin",
          "/nix/store/00000000000000000000000000000000-nushell",
        ],
        credentials.assert_zero_clan_vars primary_out,
        credentials.assert_zero_clan_vars failover_out,

        # Declarative 6-layer CA-plane manifest (/etc/mantle-ca/ca-plane.json)
        primary.files."mantle-ca/ca-plane.json".mode == "0644",
        ca_plane.schema == "mantle.ca-plane-manifest.v1",
        ca_plane.host_name == "aspen2",
        ca_plane.host_role == "primary",
        ca_plane.store_prefix == "/mantle/store",
        ca_plane.mantle_store_dir == "/mantle/store",
        ca_plane.unified_state_dir == "/var/lib/kiln-mantle/state",
        ca_plane.lazy_mount_dir == "/mantle/lazy-store",
        ca_plane.lazy_store_enable == true,
        ca_plane.unify_blobs_enable == true,
        disabled_ca_plane.lazy_store_enable == false,
        disabled_ca_plane.unify_blobs_enable == false,
        ca_plane.ucan_key_dir == "/var/lib/kiln-mantle/ucan",
        ca_plane.ucan_token_file == "/run/mantle-ca/cas-put.ucan",
        ca_plane.hyperstore_quorum == 2,
        ca_plane.peer_timeout_ms == 1500,
        ca_plane.lazy_store_roots_file == "/etc/mantle-ca/lazy-store-roots.json",
        ca_plane.lazy_store_roots == {
          store_paths = ["/mantle/store/mantle-current"],
          substituters = ["http://127.0.0.1:7780"],
        },
        ca_plane.replicated_roots == [
          "receipt-chain-head",
          "lattice-store-root",
          "pathinfo-root",
          "tree-main-kiln",
          "tree-main-onix-core",
          "app-state-root",
          "model-assets-root",
        ],
        ca_plane.ca_backed_state_dirs == [],
        ca_plane.ca_model_assets == [],
        primary.files."mantle-ca/lazy-store-roots.json".mode == "0644",
        lazy_roots_doc.schema == "mantle.lazy-store-roots.v1",
        lazy_roots_doc.store_paths == ["/mantle/store/mantle-current"],
        lazy_roots_doc.substituters == ["http://127.0.0.1:7780"],
        ca_contracts.is_seeded_lazy_store_roots lazy_roots_doc,
        ca_contracts.assert_no_split_mantle_state_dirs primary,
        ca_contracts.assert_no_split_mantle_state_dirs failover,
        ca_plane.cas_url == "http://127.0.0.1:7780",
        ca_plane.aspen_vault_url == "http://127.0.0.1:8443",
        ca_plane.peers_file == "/etc/kiln/mantle-cas-peers.json",
        ca_plane.layer1_store_overlay.state_dir == "/var/lib/kiln-mantle/state",
        ca_plane.layer1_store_overlay.store_prefix == "/mantle/store",
        ca_plane.layer2_tree_cache_dir == "/var/lib/kiln-mantle/trees",
        ca_plane.layer3_hyperstore_dir == "/var/lib/kiln-mantle/hyperstore",
        ca_plane.layer4_receipts_dir == "/var/lib/kiln-mantle/receipts",
        ca_plane.layer5_roots_dir == "/var/lib/kiln-mantle/roots",
        ca_plane.layer6_creds_socket == "/run/onix-creds/socket",
        ca_plane.layer6_zero_clan_vars == true,
        failover_ca_plane.host_name == "aspen3",
        failover_ca_plane.host_role == "failover",
        failover_ca_plane.randomized_delay_sec == "90s",

        # Declarative UCAN policy (/etc/mantle-ca/ucan-policy.json)
        primary.files."mantle-ca/ucan-policy.json".mode == "0644",
        ucan_policy.schema == "mantle.ucan-policy.v1",
        std.array.elem "cas:put" ucan_policy.capabilities,
        std.array.elem "cas:promote" ucan_policy.capabilities,
        std.array.elem "root:set" ucan_policy.capabilities,
        std.array.elem "receipt:append" ucan_policy.capabilities,
        ucan_policy.max_ttl_secs == 3600,
        ucan_policy.max_ttl == "3600s",
        ucan_policy.require_ed25519 == true,
        ucan_policy.forbid_clan_vars == true,

        # Pure-Nushell convergence runner (/etc/mantle-ca/run-ca-sync.nu)
        primary.files."mantle-ca/run-ca-sync.nu".mode == "0755",
        std.string.contains "#!/run/current-system/sw/bin/nu" sync_script,
        std.string.contains "/v1/cas/health" sync_script,
        std.string.contains "ca-store status" sync_script,
        std.string.contains "ca-store unify-blobs" sync_script,
        std.string.contains "hyperstore stats" sync_script,
        std.string.contains "receipt append --kind sync" sync_script,
        std.string.contains "root set --name" sync_script,
        std.string.contains "receipt-chain-head" sync_script,
        std.string.contains "lattice-store-root" sync_script,
        std.string.contains "pathinfo-root" sync_script,
        std.string.contains "tree-main-kiln" sync_script,
        std.string.contains "tree-main-onix-core" sync_script,
        std.string.contains "app-state-root" sync_script,
        std.string.contains "app_state_root" sync_script,
        std.string.contains "model-assets-root" sync_script,
        std.string.contains "model_assets_root" sync_script,
        std.string.contains "model-assets-stamp.json" sync_script,
        std.string.contains "--hardlink-cas-dir" sync_script,
        std.string.contains "replicated_roots_status" sync_script,
        std.string.contains "ucan_enforced" sync_script,
        std.string.contains "unified_state_dir" sync_script,
        std.string.contains "MANTLE_CAS_UCAN_TOKEN_FILE" sync_script,
        std.string.contains "MANTLE_CAS_PEER_TIMEOUT_MS" sync_script,
        std.string.contains "root sync" sync_script,
        std.string.contains "ca-plane-status.json" sync_script,
        std.string.contains "mantle_store" sync_script,
        std.string.contains "mantle-store-manifest.json" sync_script,
        std.string.contains "zero_nix_elf_verified" sync_script,
        std.string.contains "b3sum" sync_script,

        # Pure-Nushell UCAN token minter unit + timer (30min rotation, 3600s TTL, 0600 atomic write)
        primary.files."mantle-ca/mint-ucan-token.nu".mode == "0755",
        std.string.contains "ucan keygen --out-dir" mint_script,
        std.string.contains "ucan mint" mint_script,
        std.string.contains "--ttl-secs 3600" mint_script,
        std.string.contains "--resource /v1/cas/" mint_script,
        std.array.elem "mantle-cas-http.service" mint_unit.After,
        mint_svc.UMask == "0077",
        mint_svc.RuntimeDirectory == "mantle-ca",
        mint_svc.RuntimeDirectoryMode == "0700",
        mint_svc.ExecStart == "/run/current-system/sw/bin/nu --no-config-file /etc/mantle-ca/mint-ucan-token.nu",
        mint_timer.OnUnitActiveSec == "30min",
        mint_timer.Unit == "mantle-ca-ucan-mint.service",
        primary.units."mantle-ca-ucan-mint.timer".wanted_by == ["timers.target"],

        # Pure-Nushell /mantle/store preferred binary launcher (/etc/mantle-ca/exec-mantle.nu)
        primary.files."mantle-ca/exec-mantle.nu".mode == "0755",
        std.string.contains "#!/run/current-system/sw/bin/nu" exec_mantle_script,
        std.string.contains "def --wrapped main [fallback: string, ...rest: string]" exec_mantle_script,
        std.string.contains "/mantle/store/($store_base)/bin/mantle" exec_mantle_script,
        std.string.contains "exec $relocated ...$rest" exec_mantle_script,
        std.string.contains "exec $fallback ...$rest" exec_mantle_script,

        # Safe host-visible FUSE3 lazy store unit (ConditionPathExists=/dev/fuse, MountFlags=shared, zero mount-namespace isolation)
        primary.files."mantle-ca/launch-lazy-store.nu".mode == "0755",
        std.string.contains "lazy-mount" lazy_script,
        std.string.contains "/dev/fuse" lazy_script,
        std.string.contains "is-fuse-mounted" lazy_script,
        std.string.contains "/proc/mounts" lazy_script,
        std.string.contains "/v1/cas/health" lazy_script,
        std.string.contains "local_paths" lazy_script,
        std.string.contains "runtime_only_legacy_nix" lazy_script,
        std.string.contains "/etc/mantle-ca/lazy-store-roots.json" lazy_script,
        std.string.contains "MANTLE_CAS_PEER_TIMEOUT_MS" lazy_script,
        lazy_unit.ConditionPathExists == "/dev/fuse",
        std.array.elem "mantle-cas-http.service" lazy_unit.After,
        std.array.elem "MANTLE_CAS_PEER_TIMEOUT_MS=1500" lazy_svc.Environment,
        std.array.elem "PATH=/run/wrappers/bin:/run/current-system/sw/bin:/usr/bin:/bin" lazy_svc.Environment,
        std.array.any
          (fun e => std.string.is_match "^PATH=([^:]*:)*(/run/wrappers/bin):([^:]*:)*(/run/current-system/sw/bin)(:|$)" e)
          lazy_svc.Environment,
        lazy_svc.ExecStopPost == "-/run/wrappers/bin/fusermount3 -uz /mantle/lazy-store",
        std.string.contains "fusermount3 -uz" lazy_svc.ExecStopPost,
        lazy_svc.MountFlags == "shared",
        !(std.record.has_field "ProtectHome" lazy_svc),
        !(std.record.has_field "InaccessiblePaths" lazy_svc),
        ca_contracts.assert_host_visible_fuse_mount primary_out,
        lazy_svc.ExecStart == "/run/current-system/sw/bin/nu --no-config-file /etc/mantle-ca/launch-lazy-store.nu",
        primary.units."mantle-lazy-store.service".wanted_by == ["multi-user.target"],
        !(std.record.has_field "mantle-lazy-store.service" disabled.units),

        # Hardened systemd service & staggered primary/failover timers
        std.array.elem "mantle-cas-http.service" primary_unit.After,
        std.array.elem "mantle-ca-ucan-mint.service" primary_unit.After,
        std.array.elem "aspen-vault.service" primary_unit.After,
        std.array.elem "onix-creds-agent.socket" primary_unit.After,
        primary_svc.Type == "oneshot",
        primary_svc.User == "brittonr",
        primary_svc.Group == "brittonr",
        primary_svc.NoNewPrivileges == "true",
        primary_svc.ProtectSystem == "strict",
        primary_svc.PrivateTmp == "true",
        primary_svc.InaccessiblePaths == ["/run/secrets"],
        std.array.elem "/var/lib/kiln-mantle" primary_svc.ReadWritePaths,
        std.array.elem "-/run/mantle-ca" primary_svc.ReadWritePaths,
        primary_svc.ExecStart == "/run/current-system/sw/bin/nu --no-config-file /etc/mantle-ca/run-ca-sync.nu",
        std.array.elem "MANTLE_CA_HOST_ROLE=primary" primary_svc.Environment,
        std.array.elem "MANTLE_CA_UNIFY_BLOBS_ENABLE=true" primary_svc.Environment,
        std.array.elem "MANTLE_CA_UNIFY_BLOBS_ENABLE=false" disabled_svc.Environment,
        std.string.contains "MANTLE_CA_UNIFY_BLOBS_ENABLE" sync_script,
        std.array.elem "MANTLE_CAS_UCAN_TOKEN_FILE=/run/mantle-ca/cas-put.ucan" primary_svc.Environment,
        std.array.elem "MANTLE_CAS_PEER_TIMEOUT_MS=1500" primary_svc.Environment,
        primary_timer.OnBootSec == "45s",
        primary_timer.OnUnitActiveSec == "5min",
        primary_timer.RandomizedDelaySec == "10s",
        primary_timer.Persistent == "true",
        primary_timer.Unit == "mantle-ca-sync.service",
        primary.units."mantle-ca-sync.timer".wanted_by == ["timers.target"],
        std.array.elem "MANTLE_CA_HOST_ROLE=failover" failover_svc.Environment,
        failover_timer.OnBootSec == "45s",
        failover_timer.OnUnitActiveSec == "5min",
        failover_timer.RandomizedDelaySec == "90s",
        failover_timer.Persistent == "true",
        failover.units."mantle-ca-sync.timer".wanted_by == ["timers.target"],

        # Tmpfiles provisioning /mantle/store and all unified CA directories under state_root (zero split state dirs)
        std.array.elem "d /mantle/store 0755 root root -" primary.tmpfiles,
        std.array.elem "d! /mantle/lazy-store 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/ucan 0700 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /run/mantle-ca 0700 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/state 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/trees 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/hyperstore 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/receipts 0755 brittonr brittonr -" primary.tmpfiles,
        std.array.elem "d /var/lib/kiln-mantle/roots 0755 brittonr brittonr -" primary.tmpfiles,

        # Positive & fail-closed negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_defaults),
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_defaults & { host_name | force = "aspen3", host_role | force = "failover", randomized_delay_sec | force = "90s" }
          )
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { host_name | force = "" }))
          "host_name must be a non-empty hostname",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { host_name | force = "aspen2/../bad" }))
          "host_name must be a non-empty hostname",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { host_role | force = "standby" }))
          "host_role must be strictly 'primary' or 'failover'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/nix/store/bad-state" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/tmp/kiln-mantle" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/var/tmp/kiln-mantle" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/run/kiln-mantle" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_root | force = "/var/lib/../etc/mantle" }))
          "state_root must be a persistent non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/nix/store" }))
          "mantle_store_dir must be a non-empty absolute path starting with '/mantle/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/mantle/../etc/store" }))
          "mantle_store_dir must be a non-empty absolute path starting with '/mantle/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "/mantle/" }))
          "mantle_store_dir must be a non-empty absolute path starting with '/mantle/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_store_dir | force = "" }))
          "mantle_store_dir must be a non-empty absolute path starting with '/mantle/'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { creds_socket | force = "/run/secrets/onix-creds.sock" }))
          "creds_socket must be a safe AF_UNIX socket path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { creds_socket | force = "/nix/store/aaaa-creds/socket" }))
          "creds_socket must be a safe AF_UNIX socket path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { creds_socket | force = "/run/onix-creds/../socket" }))
          "creds_socket must be a safe AF_UNIX socket path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { peers_file | force = "/etc/kiln/../shadow" }))
          "peers_file must be a safe non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { cas_url | force = "http://0.0.0.0:7780" }))
          "cas_url must be a valid single-line http(s):// URL",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { aspen_vault_url | force = "ftp://127.0.0.1:8443" }))
          "aspen_vault_url must be a valid single-line http(s):// URL",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { sync_interval | force = "bogus" }))
          "sync_interval must be a valid positive systemd duration",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { randomized_delay_sec | force = "10s\nBad=1" }))
          "randomized_delay_sec must be a valid positive systemd duration",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_bin | force = "/nix/store/0000-mantle/bin/mantle" }))
          "mantle_bin must be a safe non-store absolute executable path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { nu_bin | force = "/run/current-system/sw/bin/nix" }))
          "nu_bin must be a safe non-store absolute executable path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { unified_state_dir | force = "/root/.local/state/onix" }))
          "unified_state_dir must equal '/var/lib/kiln-mantle/state'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lazy_mount_dir | force = "/nix/lazy-store" }))
          "lazy_mount_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lazy_mount_dir | force = "/mantle/store" }))
          "lazy_mount_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { ucan_key_dir | force = "/run/secrets/ucan" }))
          "ucan_key_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { ucan_token_file | force = "/nix/store/aaaa/cas-put.ucan" }))
          "ucan_token_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { hyperstore_quorum | force = 1 }))
          "hyperstore_quorum must be an integer >= 2",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { peer_timeout_ms | force = 5000 }))
          "BoundedPeerTimeoutMs",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lazy_store_roots | force = { store_paths = [], substituters = ["http://127.0.0.1:7780"] } }))
          "SeededLazyStoreRoots",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lazy_store_roots | force = { store_paths = ["/mantle/store/mantle-current"], substituters = [] } }))
          "SeededLazyStoreRoots",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { ca_model_assets | force = [{ name = "bad", source_path = "/run/secrets/model", chunk_bytes = 4194304, root_name = "model-assets-root" }] }))
          "CaModelAsset",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { ca_model_assets | force = [{ name = "bad", source_path = "/var/lib/models", chunk_bytes = 4194304, root_name = "wrong-root" }] }))
          "CaModelAsset",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { replicated_roots | force = ["receipt-chain-head", "lattice-store-root", "pathinfo-root", "tree-main-kiln", "tree-main-onix-core"] }))
          "replicated_roots must contain all 7 canonical control-plane roots",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { ca_backed_state_dirs | force = ["/run/secrets/bad"] }))
          "ca_backed_state_dirs",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
