# Zero-SSH pull-based OnixOS fleet convergence daemon (`onixos-converged.service`).
#
# Runs `kiln iroh-converge daemon` over direct-LAN Iroh QUIC (`/onix/fleet-state/1`),
# reconciling authority-signed desired generations against host-signed telemetry,
# QEMU Gate 1-10 verification receipts, Raft quorum readiness, rollout waves, and
# exclusive `/nix/var/onixos/gc.lock` mutual exclusion:
#   1. Disabled by default (`enable = false`, `mode = "observe_only"`). When
#      disabled, only the persistent `/var/lib/onixos-converged` tmpfiles rule
#      and `/etc/onix/converged-policy.json` (`enabled = false`) are emitted —
#      zero systemd units and zero firewall openings.
#   2. When `enable = true`:
#      - Runs `kiln iroh-converge daemon` with explicit `--fleet`,
#        `--iroh-secret-key`, `--gc-lock`, `--watermark-file`,
#        `--pending-switch-file`, `--quorum-policy`, optional
#        `--raft-status-file`, bounded timeouts, and mandatory QEMU receipt
#        enforcement (`--require-qemu-receipt true` by default).
#      - Enforces `ProtectSystem=strict` and explicit `ReadWritePaths`:
#        `observe_only` keeps `/nix/store` and `/nix/var/nix/profiles` strictly
#        read-only; `apply` explicitly grants write access to `/nix/store` and
#        `/nix/var/nix/profiles`.
#      - Enforces `transport_policy = "iroh_only"` (zero unauthenticated HTTP
#        listener, zero `0.0.0.0` bind, zero Tailscale interface).
#
# Zero `nix`/`nix-store` packages, zero Clan vars, pure Nickel.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let fleet_contracts = import "../lib/fleet-contracts.ncl" in
  let is_valid_state_dir = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/tmp" || std.string.is_match "^/tmp/" v)
    && !(v == "/var/tmp" || std.string.is_match "^/var/tmp/" v)
    && !(v == "/run" || std.string.is_match "^/run/" v)
  in
  let is_valid_state_file = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/run/secrets" || std.string.is_match "^/run/secrets/" v)
    && !(v == "/tmp" || std.string.is_match "^/tmp/" v)
    && !(v == "/var/tmp" || std.string.is_match "^/var/tmp/" v)
  in
  let is_valid_kiln_bin = fun v =>
    std.is_string v
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(disk_headroom.has_path_traversal v)
    && std.string.is_match "^/(nix|mantle)/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+/bin/kiln$" v
  in
  let is_valid_mode = fun v =>
    std.is_string v && (v == "observe_only" || v == "apply")
  in
  let is_valid_quorum_policy = fun v =>
    std.is_string v && (v == "require-raft-commit" || v == "peer-health-majority")
  in
  let is_valid_iface = fun v =>
    std.is_string v
    && std.string.length v > 0
    && v != "tailscale0"
    && std.string.is_match "^[A-Za-z0-9._-]+$" v
  in
  let is_int_in = fun lo hi v =>
    std.is_number v && std.number.is_integer v && v >= lo && v <= hi
  in
  let StateDirPath =
    std.contract.custom (fun label value =>
      if is_valid_state_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state_dir '%{std.to_string value}': must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run"
        |> std.contract.blame
    )
  in
  let StateFilePath =
    std.contract.custom (fun label value =>
      if is_valid_state_file value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state file path '%{std.to_string value}': must be a safe non-root absolute path outside /nix/store, /run/secrets, /tmp, and /var/tmp"
        |> std.contract.blame
    )
  in
  let KilnBin =
    std.contract.custom (fun label value =>
      if is_valid_kiln_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid kiln_bin '%{std.to_string value}': expected /nix/store/<32-char-hash>-<name>/bin/kiln"
        |> std.contract.blame
    )
  in
  let ConvergeMode =
    std.contract.custom (fun label value =>
      if is_valid_mode value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid mode '%{std.to_string value}': expected 'observe_only' or 'apply'"
        |> std.contract.blame
    )
  in
  let QuorumPolicy =
    std.contract.custom (fun label value =>
      if is_valid_quorum_policy value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid quorum_policy '%{std.to_string value}': expected 'require-raft-commit' or 'peer-health-majority'"
        |> std.contract.blame
    )
  in
  let _validate_settings_impl = fun cfg =>
    let has_kiln_bin = std.record.has_field "kiln_bin" cfg in
    let has_raft_status = std.record.has_field "raft_status_file" cfg in
    let has_receipt_dir = std.record.has_field "receipt_dir" cfg in
    let has_auth_file = std.record.has_field "authority_keys_file" cfg in
    let has_lan_iface = std.record.has_field "lan_interface" cfg in
    let has_mantle_state = std.record.has_field "mantle_state_dir" cfg in
    let has_cas_peers = std.record.has_field "mantle_cas_peers_file" cfg in
    let bad_auth_keys =
      cfg.authority_keys
      |> std.array.filter (fun k => !(fleet_contracts.is_lower_hex64 k))
    in
    if !(is_valid_mode cfg.mode) then
      'Error { message = "onixos-converged: mode must be 'observe_only' or 'apply'" }
    else if cfg.transport_policy != "iroh_only" then
      'Error { message = "onixos-converged: transport_policy must be 'iroh_only' (unauthenticated HTTP listeners are forbidden)" }
    else if has_kiln_bin && disk_headroom.has_path_traversal cfg.kiln_bin then
      'Error { message = "onixos-converged: kiln_bin rejects path traversal '..'" }
    else if has_kiln_bin && !(is_valid_kiln_bin cfg.kiln_bin) then
      'Error { message = "onixos-converged: invalid kiln_bin (expected /nix/store/<32-char-hash>-<name>/bin/kiln)" }
    else if !(disk_headroom.is_safe_absolute_path cfg.fleet_manifest_path) || disk_headroom.parent_dir cfg.fleet_manifest_path == "/" then
      'Error { message = "onixos-converged: fleet_manifest_path must be a safe non-root absolute path inside a non-root parent directory" }
    else if !(disk_headroom.is_safe_absolute_path cfg.iroh_secret_key_path) || disk_headroom.parent_dir cfg.iroh_secret_key_path == "/" then
      'Error { message = "onixos-converged: iroh_secret_key_path must be a safe non-root absolute path inside a non-root parent directory" }
    else if std.string.is_match "^/nix/store(/|$)" cfg.iroh_secret_key_path || std.string.is_match "^/run/secrets(/|$)" cfg.iroh_secret_key_path then
      'Error { message = "onixos-converged: iroh_secret_key_path must live outside /nix/store and /run/secrets" }
    else if !(is_valid_state_dir cfg.state_dir) then
      'Error { message = "onixos-converged: state_dir must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run" }
    else if has_mantle_state && !(is_valid_state_dir cfg.mantle_state_dir) then
      'Error { message = "onixos-converged: mantle_state_dir must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run" }
    else if has_cas_peers && (!(disk_headroom.is_safe_absolute_path cfg.mantle_cas_peers_file) || disk_headroom.parent_dir cfg.mantle_cas_peers_file == "/") then
      'Error { message = "onixos-converged: mantle_cas_peers_file must be a safe non-root absolute path inside a non-root parent directory" }
    else if !(disk_headroom.is_safe_absolute_path cfg.gc_lock_file) || disk_headroom.parent_dir cfg.gc_lock_file == "/" then
      'Error { message = "onixos-converged: gc_lock_file must be a safe non-root absolute path inside a non-root parent directory" }
    else if !(is_valid_state_file cfg.watermark_file) then
      'Error { message = "onixos-converged: watermark_file must be a safe non-root absolute path outside /nix/store, /run/secrets, /tmp, and /var/tmp" }
    else if !(is_valid_state_file cfg.pending_switch_file) then
      'Error { message = "onixos-converged: pending_switch_file must be a safe non-root absolute path outside /nix/store, /run/secrets, /tmp, and /var/tmp" }
    else if !(is_valid_quorum_policy cfg.quorum_policy) then
      'Error { message = "onixos-converged: quorum_policy must be 'require-raft-commit' or 'peer-health-majority'" }
    else if cfg.quorum_policy == "require-raft-commit" && !has_raft_status then
      'Error { message = "onixos-converged: quorum_policy 'require-raft-commit' requires explicit raft_status_file (or use 'peer-health-majority')" }
    else if has_raft_status && (!(disk_headroom.is_safe_absolute_path cfg.raft_status_file) || disk_headroom.parent_dir cfg.raft_status_file == "/") then
      'Error { message = "onixos-converged: raft_status_file must be a safe non-root absolute path inside a non-root parent directory" }
    else if has_raft_status && (std.string.is_match "^/nix/store(/|$)" cfg.raft_status_file || std.string.is_match "^/run/secrets(/|$)" cfg.raft_status_file) then
      'Error { message = "onixos-converged: raft_status_file must live outside /nix/store and /run/secrets" }
    else if has_receipt_dir && !(is_valid_state_dir cfg.receipt_dir) then
      'Error { message = "onixos-converged: receipt_dir must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run" }
    else if has_auth_file && (!(disk_headroom.is_safe_absolute_path cfg.authority_keys_file) || disk_headroom.parent_dir cfg.authority_keys_file == "/") then
      'Error { message = "onixos-converged: authority_keys_file must be a safe non-root absolute path inside a non-root parent directory" }
    else if std.array.length cfg.authority_keys > 64 then
      'Error { message = "onixos-converged: authority_keys exceeds maximum 64 entries" }
    else if std.array.length bad_auth_keys > 0 then
      'Error { message = "onixos-converged: authority_keys must contain only 64-character lowercase hex Ed25519 keys" }
    else if fleet_contracts.has_duplicates cfg.authority_keys then
      'Error { message = "onixos-converged: authority_keys must not contain duplicates" }
    else if !(is_int_in 30 3600 cfg.rollback_timer_secs) then
      'Error { message = "onixos-converged: rollback_timer_secs must be an integer in 30..=3600" }
    else if !(is_int_in 10 3600000 cfg.poll_interval_ms) then
      'Error { message = "onixos-converged: poll_interval_ms must be an integer in 10..=3600000" }
    else if !(is_int_in 1 300000 cfg.mesh_op_timeout_ms) then
      'Error { message = "onixos-converged: mesh_op_timeout_ms must be an integer in 1..=300000" }
    else if !(is_int_in 1 1800000 cfg.command_timeout_ms) then
      'Error { message = "onixos-converged: command_timeout_ms must be an integer in 1..=1800000" }
    else if !(is_int_in 1 300000 cfg.shutdown_timeout_ms) then
      'Error { message = "onixos-converged: shutdown_timeout_ms must be an integer in 1..=300000" }
    else if !(disk_headroom.is_positive_int cfg.min_free_gb) then
      'Error { message = "onixos-converged: min_free_gb must be a positive integer (>= 1)" }
    else if !(is_int_in 1 65535 cfg.fleet_state_port) then
      'Error { message = "onixos-converged: fleet_state_port must be an integer port in 1..=65535" }
    else if cfg.fleet_state_port == 7782 then
      'Error { message = "onixos-converged: forbids UDP port 7782 (reserved by p2p-builder-pool.service)" }
    else if has_lan_iface && !(is_valid_iface cfg.lan_interface) then
      'Error { message = "onixos-converged: lan_interface must be a valid physical interface name (tailscale0 is forbidden)" }
    else if cfg.open_firewall && !has_lan_iface then
      'Error { message = "onixos-converged: open_firewall=true requires explicit lan_interface (refusing to open UDP port on all interfaces/WAN)" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/onixos-converged",
        description = "Zero-SSH pull-based OnixOS fleet convergence daemon (`kiln iroh-converge daemon`) with GC lock coordination, replay watermark, pending-switch recovery, Raft quorum gating, and strict systemd hardening.",
        categories = ["onixos", "fleet", "iroh", "deployment"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits onixos-converged.service, /var/lib/onixos-converged tmpfiles, /etc/onix/converged-policy.json, and optional LAN-scoped UDP firewall rules for native OnixOS hosts.",
          },
        ],
      },
      packages = [
        "kiln",
      ],
      roles.host =
        {
          enable
            | doc "Enable onixos-converged.service (default false; safe-disabled emits only state tmpfiles and policy JSON)."
            | Bool
            | default
            = false,
          mode
            | doc "Convergence execution mode: 'observe_only' (default; /nix/store and profiles strictly read-only) or 'apply' (explicit RW paths for activation)."
            | ConvergeMode
            | default
            = "observe_only",
          kiln_bin
            | doc "Optional explicit /nix/store/<hash>-<name>/bin/kiln path; defaults to the resolved kiln package binary."
            | KilnBin
            | optional,
          fleet_manifest_path
            | doc "Fleet Ed25519 peer & ALPN manifest passed to --fleet."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/etc/kiln/iroh-fleet.json",
          iroh_secret_key_path
            | doc "Persisted host Ed25519 Iroh secret key passed to --iroh-secret-key (outside /nix/store and /run/secrets)."
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/kiln-fleet/iroh-secret.key",
          state_dir
            | doc "Persistent state directory for replay watermark and pending-switch markers."
            | StateDirPath
            | default
            = "/var/lib/onixos-converged",
          mantle_state_dir
            | doc "Canonical shared Mantle CA-store state directory exported via ONIX_MANTLE_STATE_DIR and KILN_MANTLE_STATE."
            | StateDirPath
            | default
            = "/var/lib/kiln-mantle/state",
          mantle_cas_peers_file
            | doc "Direct-LAN Iroh CAS peer manifest path exported via MANTLE_CAS_PEERS for FastCDC Iroh delta peer sync."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/etc/kiln/mantle-cas-peers.json",
          delta_peer_sync
            | doc "Enable FastCDC Iroh delta peer sync when peers exist (--no-delta-peer is NOT forced while true)."
            | Bool
            | default
            = true,
          gc_lock_file
            | doc "Exclusive flock file coordinating convergence activation with onixos-gc (passed to --gc-lock)."
            | disk_headroom.LockFilePath
            | default
            = "/nix/var/onixos/gc.lock",
          watermark_file
            | doc "Persistent monotonic replay watermark JSON path passed to --watermark-file."
            | StateFilePath
            | default
            = "/var/lib/onixos-converged/watermark.json",
          pending_switch_file
            | doc "Persistent pending-switch marker JSON path passed to --pending-switch-file."
            | StateFilePath
            | default
            = "/var/lib/onixos-converged/pending-switch.json",
          quorum_policy
            | doc "Raft quorum policy passed to --quorum-policy ('peer-health-majority' or 'require-raft-commit'; the latter requires raft_status_file)."
            | QuorumPolicy
            | default
            = "peer-health-majority",
          raft_status_file
            | doc "Optional local JSON file exposing {\"raft_commit_index\": u64} passed to --raft-status-file (required when quorum_policy = 'require-raft-commit')."
            | disk_headroom.SafeAbsolutePath
            | optional,
          receipt_dir
            | doc "Optional directory containing QEMU Gate 1-10 VerifyJobResult JSON receipts passed to --receipt-dir."
            | StateDirPath
            | optional,
          require_qemu_receipt
            | doc "Require verified QEMU Gate 1-10 receipt before applying desired generations (--require-qemu-receipt)."
            | Bool
            | default
            = true,
          authority_keys
            | doc "Optional list of trusted 64-hex lowercase Ed25519 authority public keys passed via repeatable --authority-key flags."
            | Array fleet_contracts.LowerHex64
            | default
            = [],
          authority_keys_file
            | doc "Optional file containing trusted Ed25519 authority public keys passed to --authority-keys-file."
            | disk_headroom.SafeAbsolutePath
            | optional,
          rollback_timer_secs
            | doc "Dead-man rollback timer window in seconds (30..=3600, default 180)."
            | onix.PositiveInteger
            | default
            = 180,
          poll_interval_ms
            | doc "Poll/gossip tick interval in milliseconds (10..=3600000, default 15000)."
            | onix.PositiveInteger
            | default
            = 15000,
          mesh_op_timeout_ms
            | doc "Per-operation Iroh mesh timeout in milliseconds (1..=300000, default 10000)."
            | onix.PositiveInteger
            | default
            = 10000,
          command_timeout_ms
            | doc "External activation/fetch command timeout in milliseconds (1..=1800000, default 300000)."
            | onix.PositiveInteger
            | default
            = 300000,
          shutdown_timeout_ms
            | doc "Graceful Iroh mesh shutdown timeout in milliseconds (1..=300000, default 5000)."
            | onix.PositiveInteger
            | default
            = 5000,
          min_free_gb
            | doc "Minimum free GiB required on '/' before applying a generation (converted to --min-free-bytes)."
            | onix.PositiveInteger
            | default
            = 20,
          relay_enabled
            | doc "Enable Iroh relay fallback (--relay-enabled; default false for direct-LAN underlay)."
            | Bool
            | default
            = false,
          transport_policy
            | doc "Strictly 'iroh_only'; unauthenticated HTTP listeners are forbidden."
            | fleet_contracts.IrohOnlyPolicy
            | default
            = "iroh_only",
          fleet_state_port
            | doc "Direct-LAN UDP port for /onix/fleet-state/1 (default 9425; 7782 forbidden)."
            | onix.Port
            | default
            = 9425,
          lan_interface
            | doc "Physical LAN interface name scoping the optional UDP firewall rule (required when open_firewall=true; tailscale0 is forbidden)."
            | onix.NonEmptyString
            | optional,
          open_firewall
            | doc "Open direct-LAN UDP fleet_state_port on lan_interface (default false; iroh-fleet normally opens UDP 9425; never opens TCP)."
            | Bool
            | default
            = false,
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
      let host_name = args.machine_name in
      let kiln_bin_path =
        if std.record.has_field "kiln_bin" cfg then
          cfg.kiln_bin
        else
          "%{p.kiln}/bin/kiln"
      in
      let gc_lock_parent = disk_headroom.parent_dir cfg.gc_lock_file in
      let watermark_parent = disk_headroom.parent_dir cfg.watermark_file in
      let pending_parent = disk_headroom.parent_dir cfg.pending_switch_file in
      let state_dirs =
        fleet_contracts.dedup_strings [
          cfg.state_dir,
          watermark_parent,
          pending_parent,
        ]
      in
      let state_tmpfiles =
        (
          state_dirs
          |> std.array.map (fun d => "d %{d} 0750 root root -")
        )
        @ (
          if !(std.array.elem gc_lock_parent state_dirs) && gc_lock_parent != "/nix/var/onixos" then
            ["d %{gc_lock_parent} 0755 root root -"]
          else
            []
        )
      in
      let min_free_bytes_val = cfg.min_free_gb * 1073741824 in
      let has_raft_status = std.record.has_field "raft_status_file" cfg in
      let has_receipt_dir = std.record.has_field "receipt_dir" cfg in
      let has_auth_file = std.record.has_field "authority_keys_file" cfg in
      let policy_base = {
        schema = "onix.converged-policy.v1",
        enabled = cfg.enable,
        mode = cfg.mode,
        host = host_name,
        kiln_bin = kiln_bin_path,
        fleet_manifest_path = cfg.fleet_manifest_path,
        iroh_secret_key_path = cfg.iroh_secret_key_path,
        state_dir = cfg.state_dir,
        mantle_state_dir = cfg.mantle_state_dir,
        mantle_cas_peers_file = cfg.mantle_cas_peers_file,
        delta_peer_sync = cfg.delta_peer_sync,
        force_no_delta_peer = !(cfg.delta_peer_sync),
        gc_lock_file = cfg.gc_lock_file,
        watermark_file = cfg.watermark_file,
        pending_switch_file = cfg.pending_switch_file,
        quorum_policy = cfg.quorum_policy,
        require_qemu_receipt = cfg.require_qemu_receipt,
        rollback_timer_secs = cfg.rollback_timer_secs,
        poll_interval_ms = cfg.poll_interval_ms,
        mesh_op_timeout_ms = cfg.mesh_op_timeout_ms,
        command_timeout_ms = cfg.command_timeout_ms,
        shutdown_timeout_ms = cfg.shutdown_timeout_ms,
        min_free_gb = cfg.min_free_gb,
        min_free_bytes = min_free_bytes_val,
        relay_enabled = cfg.relay_enabled,
        transport_policy = cfg.transport_policy,
        fleet_state_port = cfg.fleet_state_port,
        unauthenticated_http_forbidden = true,
        authority_keys = cfg.authority_keys,
      } in
      let policy_record =
        policy_base
        & (if has_raft_status then { raft_status_file = cfg.raft_status_file } else {})
        & (if has_receipt_dir then { receipt_dir = cfg.receipt_dir } else {})
        & (if has_auth_file then { authority_keys_file = cfg.authority_keys_file } else {})
      in
      let policy_json = std.serialize 'Json policy_record ++ "\n" in
      if !cfg.enable then
        std.seq _validated {
          output.host = {
            tmpfiles = state_tmpfiles,
            files = {
              "onix/converged-policy.json".text = policy_json,
            },
          },
        }
      else
        let bool_str = fun b => if b then "true" else "false" in
        let auth_key_flags =
          cfg.authority_keys
          |> std.array.flat_map (fun key => ["--authority-key", key])
        in
        let optional_flags =
          (if has_raft_status then ["--raft-status-file", cfg.raft_status_file] else [])
          @ (if has_receipt_dir then ["--receipt-dir", cfg.receipt_dir] else [])
          @ (if has_auth_file then ["--authority-keys-file", cfg.authority_keys_file] else [])
          @ auth_key_flags
        in
        let exec_start_args =
          [
            kiln_bin_path,
            "iroh-converge",
            "daemon",
            "--fleet",
            cfg.fleet_manifest_path,
            "--host",
            host_name,
            "--iroh-secret-key",
            cfg.iroh_secret_key_path,
            "--gc-lock",
            cfg.gc_lock_file,
            "--watermark-file",
            cfg.watermark_file,
            "--pending-switch-file",
            cfg.pending_switch_file,
            "--quorum-policy",
            cfg.quorum_policy,
            "--require-qemu-receipt",
            bool_str cfg.require_qemu_receipt,
            "--rollback-timer-secs",
            std.to_string cfg.rollback_timer_secs,
            "--poll-interval-ms",
            std.to_string cfg.poll_interval_ms,
            "--mesh-op-timeout-ms",
            std.to_string cfg.mesh_op_timeout_ms,
            "--command-timeout-ms",
            std.to_string cfg.command_timeout_ms,
            "--shutdown-timeout-ms",
            std.to_string cfg.shutdown_timeout_ms,
            "--min-free-bytes",
            std.to_string min_free_bytes_val,
            "--relay-enabled",
            bool_str cfg.relay_enabled,
          ]
          @ optional_flags
        in
        let rw_paths =
          fleet_contracts.dedup_strings (
            state_dirs
            @ [gc_lock_parent]
            @ (if cfg.mode == "apply" then ["/nix/store", "/nix/var/nix/profiles", "-%{cfg.mantle_state_dir}"] else [])
          )
        in
        let candidate_ro_paths =
          fleet_contracts.dedup_strings (
            [
              disk_headroom.parent_dir cfg.fleet_manifest_path,
              disk_headroom.parent_dir cfg.mantle_cas_peers_file,
              disk_headroom.parent_dir cfg.iroh_secret_key_path,
            ]
            @ (if cfg.mode != "apply" then ["-%{cfg.mantle_state_dir}"] else [])
            @ (if has_raft_status then [disk_headroom.parent_dir cfg.raft_status_file] else [])
            @ (if has_receipt_dir then [cfg.receipt_dir] else [])
            @ (if has_auth_file then [disk_headroom.parent_dir cfg.authority_keys_file] else [])
          )
        in
        let ro_paths =
          candidate_ro_paths
          |> std.array.filter (fun ro => !(std.array.elem ro rw_paths))
        in
        let firewall_out =
          if !cfg.open_firewall then
            {}
          else
            {
              interfaces."%{cfg.lan_interface}" = {
                allowed_tcp_ports = [],
                allowed_udp_ports = [cfg.fleet_state_port],
              },
            }
        in
        std.seq _validated {
          output.host = {
            packages = [p.kiln],
            tmpfiles = state_tmpfiles,
            files = {
              "onix/converged-policy.json".text = policy_json,
            },
            firewall = firewall_out,
            units = {
              "onixos-converged.service" = {
                sections = {
                  Unit = {
                    Description = "OnixOS zero-SSH Iroh pull-convergence daemon (%{host_name}, %{cfg.mode})",
                    ConditionPathExists = [
                      "!/etc/initrd-release",
                      cfg.fleet_manifest_path,
                    ],
                    Wants = ["network-online.target"],
                    After = ["network-online.target"],
                    StartLimitBurst = "5",
                    StartLimitIntervalSec = "60s",
                  },
                  Service = {
                    Type = "simple",
                    Environment = [
                      "ONIX_CONVERGED_MODE=%{cfg.mode}",
                      "ONIX_MANTLE_STATE_DIR=%{cfg.mantle_state_dir}",
                      "KILN_MANTLE_STATE=%{cfg.mantle_state_dir}",
                      "MANTLE_CAS_PEERS=%{cfg.mantle_cas_peers_file}",
                      "ONIX_DELTA_PEER_SYNC=%{bool_str cfg.delta_peer_sync}",
                    ],
                    ExecStart = std.string.join " " exec_start_args,
                    KillSignal = "SIGTERM",
                    TimeoutStartSec = "25s",
                    TimeoutStopSec = "30s",
                    Restart = "always",
                    RestartSec = "5s",
                    UMask = "0077",
                    NoNewPrivileges = "true",
                    PrivateTmp = "true",
                    ProtectHome = "true",
                    ProtectKernelTunables = "true",
                    ProtectKernelModules = "true",
                    ProtectKernelLogs = "true",
                    ProtectControlGroups = "true",
                    ProtectSystem = "strict",
                    ReadOnlyPaths = ro_paths,
                    ReadWritePaths = rw_paths,
                    RestrictSUIDSGID = "true",
                    LockPersonality = "true",
                    SystemCallArchitectures = "native",
                  },
                },
                wanted_by = ["multi-user.target"],
              },
            },
          },
        },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        kiln = "/nix/store/00000000000000000000000000000000-kiln",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "onixos-converged",
              role_name = 'host,
              instance_name = "onixos-converged",
              machine_name = "aspen2",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample_auth_key = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5" in
      let custom_kiln_bin = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-kiln-0.2.0/bin/kiln" in
      let disabled_default = run {} in
      let enabled_observe =
        run {
          enable | force = true,
          mode | force = "observe_only",
        }
      in
      let enabled_apply_raft =
        run {
          enable | force = true,
          mode | force = "apply",
          kiln_bin = custom_kiln_bin,
          quorum_policy | force = "require-raft-commit",
          raft_status_file = "/var/lib/kiln-fleet/raft-status.json",
          receipt_dir = "/var/lib/onixos-converged/receipts",
          authority_keys | force = [sample_auth_key],
          lan_interface = "enp191s0",
          open_firewall | force = true,
        }
      in
      let disabled_policy = std.deserialize 'Json disabled_default.files."onix/converged-policy.json".text in
      let observe_policy = std.deserialize 'Json enabled_observe.files."onix/converged-policy.json".text in
      let apply_policy = std.deserialize 'Json enabled_apply_raft.files."onix/converged-policy.json".text in
      let observe_unit = enabled_observe.units."onixos-converged.service" in
      let apply_unit = enabled_apply_raft.units."onixos-converged.service" in
      let observe_exec = observe_unit.sections.Service.ExecStart in
      let apply_exec = apply_unit.sections.Service.ExecStart in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # Defaults JSON-serializable, strictly zero-Nix, safe-disabled by default
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        disabled_policy.schema == "onix.converged-policy.v1",
        disabled_policy.enabled == false,
        disabled_policy.mode == "observe_only",
        disabled_policy.unauthenticated_http_forbidden == true,
        std.record.fields disabled_default.units == [],
        disabled_default.firewall.allowed_tcp_ports == [],
        disabled_default.firewall.allowed_udp_ports == [],
        std.array.elem "d /var/lib/onixos-converged 0750 root root -" disabled_default.tmpfiles,

        # Positive: enabled observe_only unit & strict ProtectSystem hardening (no /nix/store RW!)
        observe_policy.enabled == true,
        observe_policy.mode == "observe_only",
        observe_policy.quorum_policy == "peer-health-majority",
        observe_policy.transport_policy == "iroh_only",
        observe_policy.mantle_state_dir == "/var/lib/kiln-mantle/state",
        observe_policy.mantle_cas_peers_file == "/etc/kiln/mantle-cas-peers.json",
        observe_policy.delta_peer_sync == true,
        observe_policy.force_no_delta_peer == false,
        observe_unit.wanted_by == ["multi-user.target"],
        observe_unit.sections.Service.ProtectSystem == "strict",
        observe_unit.sections.Service.NoNewPrivileges == "true",
        std.array.elem "ONIX_MANTLE_STATE_DIR=/var/lib/kiln-mantle/state" observe_unit.sections.Service.Environment,
        std.array.elem "KILN_MANTLE_STATE=/var/lib/kiln-mantle/state" observe_unit.sections.Service.Environment,
        std.array.elem "MANTLE_CAS_PEERS=/etc/kiln/mantle-cas-peers.json" observe_unit.sections.Service.Environment,
        std.array.elem "ONIX_DELTA_PEER_SYNC=true" observe_unit.sections.Service.Environment,
        std.array.elem "/var/lib/onixos-converged" observe_unit.sections.Service.ReadWritePaths,
        std.array.elem "/nix/var/onixos" observe_unit.sections.Service.ReadWritePaths,
        !(std.array.elem "/nix/store" observe_unit.sections.Service.ReadWritePaths),
        !(std.array.elem "/nix/var/nix/profiles" observe_unit.sections.Service.ReadWritePaths),
        !(std.array.elem "-/var/lib/kiln-mantle/state" observe_unit.sections.Service.ReadWritePaths),
        std.array.elem "-/var/lib/kiln-mantle/state" observe_unit.sections.Service.ReadOnlyPaths,
        std.string.contains "/bin/kiln iroh-converge daemon " observe_exec,
        std.string.contains "--fleet /etc/kiln/iroh-fleet.json" observe_exec,
        std.string.contains "--host aspen2" observe_exec,
        std.string.contains "--iroh-secret-key /var/lib/kiln-fleet/iroh-secret.key" observe_exec,
        std.string.contains "--gc-lock /nix/var/onixos/gc.lock" observe_exec,
        std.string.contains "--watermark-file /var/lib/onixos-converged/watermark.json" observe_exec,
        std.string.contains "--pending-switch-file /var/lib/onixos-converged/pending-switch.json" observe_exec,
        std.string.contains "--quorum-policy peer-health-majority" observe_exec,
        std.string.contains "--require-qemu-receipt true" observe_exec,
        !(std.string.contains "--no-delta-peer" observe_exec),
        !(std.string.contains "0.0.0.0" observe_exec),
        enabled_observe.firewall.allowed_tcp_ports == [],
        enabled_observe.firewall.allowed_udp_ports == [],

        # Positive: enabled apply mode with require-raft-commit + raft_status_file + LAN UDP firewall
        apply_policy.mode == "apply",
        apply_policy.quorum_policy == "require-raft-commit",
        apply_policy.raft_status_file == "/var/lib/kiln-fleet/raft-status.json",
        apply_policy.delta_peer_sync == true,
        apply_policy.force_no_delta_peer == false,
        std.array.elem "/nix/store" apply_unit.sections.Service.ReadWritePaths,
        std.array.elem "/nix/var/nix/profiles" apply_unit.sections.Service.ReadWritePaths,
        std.array.elem "-/var/lib/kiln-mantle/state" apply_unit.sections.Service.ReadWritePaths,
        !(std.string.contains "--no-delta-peer" apply_exec),
        std.string.contains custom_kiln_bin apply_exec,
        std.string.contains "--quorum-policy require-raft-commit" apply_exec,
        std.string.contains "--raft-status-file /var/lib/kiln-fleet/raft-status.json" apply_exec,
        std.string.contains "--receipt-dir /var/lib/onixos-converged/receipts" apply_exec,
        std.string.contains "--authority-key %{sample_auth_key}" apply_exec,
        enabled_apply_raft.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        enabled_apply_raft.firewall.interfaces.enp191s0.allowed_udp_ports == [9425],

        # Positive & negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_defaults),
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_defaults
            & {
              enable | force = true,
              mode | force = "apply",
              quorum_policy | force = "require-raft-commit",
              raft_status_file = "/var/lib/kiln-fleet/raft-status.json",
              lan_interface = "enp191s0",
              open_firewall | force = true,
            }
          )
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mode | force = "unsafe" }))
          "observe_only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { transport_policy | force = "http" }))
          "iroh_only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { quorum_policy | force = "require-raft-commit" }))
          "requires explicit raft_status_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { quorum_policy | force = "bogus" }))
          "quorum_policy",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { iroh_secret_key_path | force = "/nix/store/bad-key" }))
          "outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { iroh_secret_key_path | force = "/run/secrets/bad-key" }))
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_dir | force = "/tmp/converged" }))
          "outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { gc_lock_file | force = "/gc.lock" }))
          "non-root parent directory",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { watermark_file | force = "/var/lib/../etc/watermark.json" }))
          "watermark_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { pending_switch_file | force = "/nix/store/pending.json" }))
          "pending_switch_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { kiln_bin = "/usr/bin/kiln" }))
          "invalid kiln_bin",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { authority_keys | force = ["not-64-hex"] }))
          "64-character lowercase hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { authority_keys | force = [sample_auth_key, sample_auth_key] }))
          "duplicates",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rollback_timer_secs | force = 10 }))
          "30..=3600",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { poll_interval_ms | force = 5 }))
          "10..=3600000",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { fleet_state_port | force = 7782 }))
          "7782",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { open_firewall | force = true }))
          "requires explicit lan_interface",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_interface = "tailscale0" }))
          "tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_state_dir | force = "/nix/store/mantle" }))
          "mantle_state_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { mantle_cas_peers_file | force = "/peers.json" }))
          "mantle_cas_peers_file",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
