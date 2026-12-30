# Native OnixOS Aspen Vault Authority daemon (`aspen-vault.service`).
#
# Runs either the standalone minimal-TCB `aspen-vault serve` binary (when
# `aspen_vault_bin` is set) or legacy `molten vault serve` (from `brittonr/aspen`)
# as a hardened, unprivileged systemd service serving envelope-encrypted secrets
# over loopback HTTP (`/v1/secrets/*`) and optional direct-LAN Iroh ALPN
# (`/onix/secrets/1`):
# - Static dedicated `aspen-vault` user/group + `0700` state directory
# - Strict systemd sandboxing (`NoNewPrivileges`, `ProtectSystem=strict`,
#   `ProtectHome`, `PrivateTmp`, `PrivateDevices`, `InaccessiblePaths=/run/secrets`,
#   `UMask=0077`, `MemoryDenyWriteExecute`, `SystemCallFilter`)
# - Compile-time contracts rejecting `/nix/store/...`, raw `/run/secrets/...`,
#   path traversal `..`, malformed `listen_addr`/`iroh_listen`, invalid
#   `state_dir`, inline secrets, and `--peer-map` / `--iroh-listen` without
#   `iroh_key_file`.
# - Zero Clan `vars/` dependency when using a local host-sealed KEK path such as
#   `/var/lib/aspen-vault/kek.key` or an AF_UNIX credential socket (`'Socket`),
#   while still supporting typed `/run/artifacts/` bindings via `CredentialSource`.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let shell_arg = fleet.shell_arg in
  let is_valid_port_str = fun port_str =>
    if !(std.is_string port_str) || !(std.string.is_match "^[1-9][0-9]{0,4}$" port_str) then
      false
    else
      let port_num = std.string.to_number port_str in
      port_num >= 1 && port_num <= 65535
  in
  let is_valid_ipv4 = fun ip =>
    let octets = std.string.split "." ip in
    std.array.length octets == 4
    && (
      octets
      |> std.array.all (fun oct =>
        std.string.is_match "^(0|[1-9][0-9]{0,2})$" oct
        && std.string.to_number oct <= 255
      )
    )
  in
  let is_valid_socket_addr = fun v =>
    if !(std.is_string v) || std.string.length v < 3 || std.string.is_match "[\\s\\n\\r]" v then
      false
    else if std.string.is_match "^\\[[0-9A-Fa-f:]+\\]:[1-9][0-9]{0,4}$" v then
      let parts = std.string.split "]:" v in
      std.array.length parts == 2 && is_valid_port_str (std.array.at 1 parts)
    else if std.string.is_match "^[0-9.]+:[1-9][0-9]{0,4}$" v then
      let parts = std.string.split ":" v in
      std.array.length parts == 2
      && is_valid_ipv4 (std.array.at 0 parts)
      && is_valid_port_str (std.array.at 1 parts)
    else
      false
  in
  let extract_socket_port = fun addr =>
    let parts = std.string.split ":" addr in
    std.string.to_number (std.array.last parts)
  in
  let is_valid_state_dir = fun v =>
    std.is_string v
    && std.string.length v > 1
    && std.string.is_match "^/[^\\s\\n\\r]+$" v
    && !(std.string.is_match "/$" v)
    && !(credentials.has_path_traversal v)
    && !(credentials.is_forbidden_secret_path v)
    && !(std.string.is_match "^/(nix|mantle)/store(/|$)" v)
  in
  let is_under_dir = fun dir path =>
    path == dir || std.string.is_match "^%{dir}/" path
  in
  let is_valid_aspen_vault_bin = fun v =>
    std.is_string v
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(credentials.has_path_traversal v)
    && std.string.is_match "^/(nix|mantle)/store/([a-z0-9]{32}|[0-9a-f]{64})-[A-Za-z0-9._+-]+/bin/aspen-vault$" v
  in
  let is_valid_peer_machine_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z][a-z0-9_-]{0,63}$" v
  in
  let PeerMachineName =
    std.contract.custom (fun label value =>
      if is_valid_peer_machine_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid peer/user slug '%{std.to_string value}': expected ^[a-z][a-z0-9_-]{0,63}$"
        |> std.contract.blame
    )
  in
  let store_root_of_bin = fun bin_path =>
    let suffix = "/bin/aspen-vault" in
    std.string.substring 0 (std.string.length bin_path - std.string.length suffix) bin_path
  in
  let StandaloneVaultBin =
    std.contract.custom (fun label value =>
      if is_valid_aspen_vault_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid aspen_vault_bin '%{std.to_string value}': expected /(nix|mantle)/store/<32-char-hash>-<name>/bin/aspen-vault"
        |> std.contract.blame
    )
  in
  let SocketAddr =
    std.contract.custom (fun label value =>
      if is_valid_socket_addr value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid socket address '%{std.to_string value}': expected IPv4:port or [IPv6]:port with port 1..=65535"
        |> std.contract.blame
    )
  in
  let StateDirPath =
    std.contract.custom (fun label value =>
      if is_valid_state_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state_dir '%{std.to_string value}': must be a non-root, non-store, traversal-free absolute path without trailing '/' or /run/secrets"
        |> std.contract.blame
    )
  in
  let is_alpn_id = fun v =>
    std.is_string v && std.array.elem v ["/onix/vault/1", "/onix/secrets/1"]
  in
  let is_valid_port = fun v =>
    std.is_number v && std.number.is_integer v && v >= 1 && v <= 65535
  in
  let AlpnId =
    std.contract.custom (fun label value =>
      if is_alpn_id value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid iroh_alpn '%{std.to_string value}': expected /onix/<service>/<version>"
        |> std.contract.blame
    )
  in
  let HostKeyPath = credentials.NonStoreSecretPath in
  let ReplicationPeer = {
    host | onix.NonEmptyString,
    lan_ipv4 | fleet.DirectLanIpv4,
    endpoint_id | fleet.LowerHex64,
    vault_port | onix.Port | default = 8444,
  }
  in
  let is_valid_peer_host = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(credentials.has_path_traversal v)
  in
  let pad3 = fun n =>
    let s = std.to_string n in
    if n < 10 then
      "00%{s}"
    else if n < 100 then
      "0%{s}"
    else
      s
  in
  let forbidden_inline_secret_fields = [
    "kek",
    "cluster_kek",
    "kek_hex",
    "iroh_key",
    "iroh_secret_key",
    "private_key",
    "secret",
    "password",
    "token",
    "bearer_token",
  ]
  in
  # Always read KEK / Iroh keys / Shamir shares via systemd's LoadCredential=
  # `%d/<credential>` path so PID 1 opens the host file as root and hands a 0400
  # copy owned by the service user, preventing dynamic UID/GID Permission denied
  # errors across hosts.
  let exec_path_of = fun src =>
    (src | credentials.CredentialSource)
    |> match {
      'Artifact ref =>
        let cred = if std.record.has_field "credential" ref then ref.credential else ref.file in
        "%d/%{cred}",
      'Socket { credential, .. } => "%d/%{credential}",
      'LocalFile { credential, .. } => "%d/%{credential}",
    }
  in
  let ro_paths_of = fun state_dir src =>
    (src | credentials.CredentialSource)
    |> match {
      'Artifact ref =>
        let p = credentials.runtime_path ref in
        if !(is_under_dir state_dir p) then [p] else [],
      'Socket _ => [],
      'LocalFile { path, .. } =>
        if !(is_under_dir state_dir path) then [path] else [],
    }
  in
  let _validate_settings_impl = fun cfg machine_name =>
    let present_forbidden =
      forbidden_inline_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let has_aspen_vault_bin = std.record.has_field "aspen_vault_bin" cfg in
    let has_kek_file = std.record.has_field "kek_file" cfg in
    let has_kek_source = std.record.has_field "kek_source" cfg in
    let has_kek_shares = std.record.has_field "kek_shares" cfg in
    let has_uki_policy = std.record.has_field "uki_policy_file" cfg in
    let has_iroh_source = std.record.has_field "iroh_key_source" cfg in
    let has_iroh_file = std.record.has_field "iroh_key_file" cfg in
    let has_iroh_key = has_iroh_source || has_iroh_file in
    let has_peer_map = std.record.has_field "peer_map_file" cfg in
    let has_iroh_listen = std.record.has_field "iroh_listen" cfg in
    let has_iroh_enabled = std.record.has_field "iroh_enabled" cfg in
    let iroh_transport_enabled = if has_iroh_enabled then cfg.iroh_enabled else true in
    let has_iroh_alpn = std.record.has_field "iroh_alpn" cfg in
    let has_iroh_port = std.record.has_field "iroh_port" cfg in
    let has_iroh_fleet_registry = std.record.has_field "iroh_fleet_registry" cfg in
    let has_self_endpoint_id = std.record.has_field "self_endpoint_id" cfg in
    let has_http_allowed_sources = std.record.has_field "http_allowed_sources" cfg in
    let has_lan_interface = std.record.has_field "lan_interface" cfg in
    let listen_ipv4 =
      if std.is_string cfg.listen_addr && std.string.is_match "^[0-9.]+:[1-9][0-9]{0,4}$" cfg.listen_addr then
        std.array.at 0 (std.string.split ":" cfg.listen_addr)
      else
        ""
    in
    let listen_is_direct_lan = fleet.is_direct_lan_ipv4 listen_ipv4 in
    let http_sources_check =
      if !has_http_allowed_sources then
        'Ok
      else if !(std.is_array cfg.http_allowed_sources) || std.array.length cfg.http_allowed_sources == 0 then
        'Error { message = "aspen-vault http_allowed_sources must be a non-empty array of exact /32 RFC1918 IPv4 addresses (subnet CIDRs such as /24 are forbidden)" }
      else if cfg.http_allowed_sources |> std.array.any (fun ip => !(fleet.is_direct_lan_ipv4 ip)) then
        'Error { message = "aspen-vault http_allowed_sources requires exact /32 RFC1918 IPv4 host addresses (CIDR ranges like /24, Tailscale CGNAT 100.64.0.0/10, and 0.0.0.0 are forbidden)" }
      else if fleet.has_duplicates cfg.http_allowed_sources then
        'Error { message = "aspen-vault http_allowed_sources must not contain duplicate IPv4 addresses" }
      else
        'Ok
    in
    let effective_iroh_port = if has_iroh_port && is_valid_port cfg.iroh_port then cfg.iroh_port else 8444 in
    let iroh_listen_ipv4 =
      if has_iroh_listen && std.is_string cfg.iroh_listen && std.string.is_match "^[0-9.]+:[1-9][0-9]{0,4}$" cfg.iroh_listen then
        std.array.at 0 (std.string.split ":" cfg.iroh_listen)
      else
        ""
    in
    let has_replication_enable = std.record.has_field "replication_enable" cfg in
    let replication_enabled = if has_replication_enable && std.is_bool cfg.replication_enable then cfg.replication_enable else false in
    let has_replication_peers = std.record.has_field "replication_peers" cfg in
    let replication_peers_list =
      if has_replication_peers && std.is_array cfg.replication_peers then cfg.replication_peers else []
    in
    let has_kek_peer_quorum = std.record.has_field "kek_peer_quorum" cfg in
    let has_lease_rotation_enable = std.record.has_field "lease_rotation_enable" cfg in
    let has_lease_rotation_schedule = std.record.has_field "lease_rotation_schedule" cfg in
    let has_extra_peers = std.record.has_field "extra_peers" cfg in
    let has_nonempty_extra_peers =
      has_extra_peers
      && std.is_record cfg.extra_peers
      && std.array.length (std.record.fields cfg.extra_peers) > 0
    in
    let extra_peers_check =
      if !has_extra_peers then
        'Ok
      else if !(std.is_record cfg.extra_peers) then
        'Error { message = "aspen-vault extra_peers must be a record mapping 64-hex endpoint_id to logical peer/user slug" }
      else if has_nonempty_extra_peers && !has_iroh_key then
        'Error { message = "aspen-vault extra_peers requires iroh_key_file or iroh_key_source" }
      else if has_nonempty_extra_peers && has_peer_map then
        'Error { message = "aspen-vault extra_peers is mutually exclusive with explicit peer_map_file" }
      else
        std.record.to_array cfg.extra_peers
        |> std.array.fold_left
          (fun acc e =>
            if acc != 'Ok then
              acc
            else
              let ep = e.field in
              let slug = e.value in
              if !(fleet.is_lower_hex64 ep) then
                'Error { message = "aspen-vault extra_peers endpoint_id '%{ep}' must be a 64-character lowercase hex Ed25519 key" }
              else if !(is_valid_peer_machine_name slug) then
                'Error { message = "aspen-vault extra_peers slug '%{std.to_string slug}' for '%{ep}' must match ^[a-z][a-z0-9_-]{0,63}$" }
              else
                let colliding_repl_ep =
                  replication_peers_list
                  |> std.array.filter (fun p => std.is_record p && std.record.has_field "endpoint_id" p && p.endpoint_id == ep && std.record.has_field "host" p && p.host != slug)
                in
                let colliding_repl_host =
                  replication_peers_list
                  |> std.array.filter (fun p => std.is_record p && std.record.has_field "host" p && p.host == slug && std.record.has_field "endpoint_id" p && p.endpoint_id != ep)
                in
                if std.array.length colliding_repl_ep > 0 then
                  let conflict = std.array.first colliding_repl_ep in
                  'Error { message = "aspen-vault extra_peers endpoint_id '%{ep}' collides with replication_peers host '%{conflict.host}' (attempted '%{slug}')" }
                else if std.array.length colliding_repl_host > 0 then
                  'Error { message = "aspen-vault extra_peers slug '%{slug}' collides with replication_peers host identity (use a distinct per-user slug)" }
                else if has_self_endpoint_id && cfg.self_endpoint_id == ep && machine_name != slug then
                  'Error { message = "aspen-vault extra_peers endpoint_id '%{ep}' collides with self_endpoint_id for host '%{machine_name}' (attempted '%{slug}')" }
                else if slug == machine_name && (!has_self_endpoint_id || cfg.self_endpoint_id != ep) then
                  'Error { message = "aspen-vault extra_peers slug '%{slug}' collides with host identity '%{machine_name}' (use a distinct per-user slug)" }
                else
                  'Ok
          )
          'Ok
    in
    let replication_peers_check =
      if !has_replication_peers then
        'Ok
      else if !(std.is_array cfg.replication_peers) then
        'Error { message = "aspen-vault replication_peers must be an array of peer records" }
      else
        let per_peer =
          cfg.replication_peers
          |> std.array.fold_left
            (fun acc peer =>
              if acc != 'Ok then
                acc
              else if !(std.is_record peer) then
                'Error { message = "aspen-vault replication_peers entries must be records" }
              else if !(std.record.has_field "host" peer) || !(is_valid_peer_host peer.host) then
                'Error { message = "aspen-vault replication_peers host must be a non-empty whitespace-free string" }
              else if peer.host == machine_name then
                'Error { message = "aspen-vault replication_peers must not include self host '%{machine_name}'" }
              else if !(std.record.has_field "lan_ipv4" peer) || !(fleet.is_direct_lan_ipv4 peer.lan_ipv4) then
                'Error { message = "aspen-vault replication_peers requires RFC1918 direct LAN IPv4 addresses (Tailscale CGNAT 100.64.0.0/10 and 0.0.0.0 are forbidden)" }
              else if !(std.record.has_field "endpoint_id" peer) || !(fleet.is_lower_hex64 peer.endpoint_id) then
                'Error { message = "aspen-vault replication_peers endpoint_id must be a 64-character lowercase hex Ed25519 key" }
              else if std.record.has_field "vault_port" peer && !(is_valid_port peer.vault_port) then
                'Error { message = "aspen-vault replication_peers vault_port must be an integer port in 1..=65535" }
              else
                'Ok
            )
            'Ok
        in
        if per_peer != 'Ok then
          per_peer
        else if fleet.has_duplicates (cfg.replication_peers |> std.array.map (fun p => p.host)) then
          'Error { message = "aspen-vault replication_peers host names must be unique" }
        else if fleet.has_duplicates (cfg.replication_peers |> std.array.map (fun p => p.lan_ipv4)) then
          'Error { message = "aspen-vault replication_peers lan_ipv4 addresses must be unique" }
        else if fleet.has_duplicates (cfg.replication_peers |> std.array.map (fun p => p.endpoint_id)) then
          'Error { message = "aspen-vault replication_peers endpoint_id values must be unique" }
        else
          'Ok
    in
    let kek_source_check =
      if has_kek_source then
        credentials.validate_credential_source cfg.kek_source
      else
        'Ok
    in
    let kek_shares_check =
      if !has_kek_shares then
        'Ok
      else if !(std.is_array cfg.kek_shares) || std.array.length cfg.kek_shares < 2 then
        'Error {
          message = "aspen-vault kek_shares requires at least 2 share paths for threshold unsealing",
        }
      else
        cfg.kek_shares
        |> std.array.fold_left
          (fun acc p =>
            if acc != 'Ok then
              acc
            else if !(std.is_string p) then
              'Error { message = "aspen-vault kek_shares entries must be string paths" }
            else if std.string.contains "," p || std.string.is_match "[\\s\\n\\r]" p then
              'Error { message = "aspen-vault kek_shares paths must not contain commas or whitespace" }
            else if credentials.is_forbidden_secret_path p then
              'Error { message = "aspen-vault kek_shares rejects raw /run/secrets paths" }
            else if credentials.has_path_traversal p then
              'Error { message = "aspen-vault kek_shares rejects path traversal '..'" }
            else if !(credentials.is_valid_non_store_secret_path p) then
              'Error {
                message = "aspen-vault kek_shares must contain non-store absolute paths (rejects /nix/store and /run/secrets)",
              }
            else
              'Ok
          )
          'Ok
    in
    let iroh_source_check =
      if has_iroh_source then
        credentials.validate_credential_source cfg.iroh_key_source
      else
        'Ok
    in
    if std.array.length present_forbidden > 0 then
      'Error {
        message = "aspen-vault rejects inline secret fields: %{std.string.join ", " present_forbidden}",
      }
    else if has_aspen_vault_bin && credentials.has_path_traversal cfg.aspen_vault_bin then
      'Error { message = "aspen-vault aspen_vault_bin rejects path traversal '..'" }
    else if has_aspen_vault_bin && !(is_valid_aspen_vault_bin cfg.aspen_vault_bin) then
      'Error {
        message = "aspen-vault invalid aspen_vault_bin '%{std.to_string cfg.aspen_vault_bin}': expected /(nix|mantle)/store/<32-or-64-char-hash>-<name>/bin/aspen-vault",
      }
    else if !(is_valid_socket_addr cfg.listen_addr) then
      'Error {
        message = "aspen-vault invalid listen_addr '%{std.to_string cfg.listen_addr}': expected IPv4:port or [IPv6]:port with port 1..=65535",
      }
    else if credentials.has_path_traversal cfg.state_dir then
      'Error { message = "aspen-vault state_dir rejects path traversal '..'" }
    else if !(is_valid_state_dir cfg.state_dir) then
      'Error {
        message = "aspen-vault state_dir must be a non-root, non-store absolute path without trailing '/' or /run/secrets",
      }
    else if has_kek_shares && (has_kek_file || has_kek_source) then
      'Error {
        message = "aspen-vault kek_shares is mutually exclusive with kek_file and kek_source",
      }
    else if kek_shares_check != 'Ok then
      kek_shares_check
    else if kek_source_check != 'Ok then
      kek_source_check
      |> match {
        'Error e => 'Error { message = "aspen-vault kek_source: %{e.message}" },
        'Ok => 'Ok,
      }
    else if !has_kek_source && !has_kek_shares && has_kek_file && credentials.is_forbidden_secret_path cfg.kek_file then
      'Error {
        message = "aspen-vault kek_file rejects raw /run/secrets paths; use a local non-store path such as /var/lib/aspen-vault/kek.key",
      }
    else if !has_kek_source && !has_kek_shares && has_kek_file && credentials.has_path_traversal cfg.kek_file then
      'Error { message = "aspen-vault kek_file rejects path traversal '..'" }
    else if !has_kek_source && !has_kek_shares && has_kek_file && !(credentials.is_valid_non_store_secret_path cfg.kek_file) then
      'Error {
        message = "aspen-vault kek_file must be a non-store absolute path (rejects /nix/store and /run/secrets)",
      }
    else if has_uki_policy && credentials.is_forbidden_secret_path cfg.uki_policy_file then
      'Error {
        message = "aspen-vault uki_policy_file rejects raw /run/secrets paths",
      }
    else if has_uki_policy && credentials.has_path_traversal cfg.uki_policy_file then
      'Error { message = "aspen-vault uki_policy_file rejects path traversal '..'" }
    else if has_uki_policy && !(credentials.is_valid_non_store_secret_path cfg.uki_policy_file) then
      'Error {
        message = "aspen-vault uki_policy_file must be a non-store absolute path (rejects /nix/store and /run/secrets)",
      }
    else if iroh_source_check != 'Ok then
      iroh_source_check
      |> match {
        'Error e => 'Error { message = "aspen-vault iroh_key_source: %{e.message}" },
        'Ok => 'Ok,
      }
    else if !has_iroh_source && has_iroh_file && credentials.is_forbidden_secret_path cfg.iroh_key_file then
      'Error {
        message = "aspen-vault iroh_key_file rejects raw /run/secrets paths",
      }
    else if !has_iroh_source && has_iroh_file && credentials.has_path_traversal cfg.iroh_key_file then
      'Error { message = "aspen-vault iroh_key_file rejects path traversal '..'" }
    else if !has_iroh_source && has_iroh_file && !(credentials.is_valid_non_store_secret_path cfg.iroh_key_file) then
      'Error {
        message = "aspen-vault iroh_key_file must be a non-store absolute path (rejects /nix/store and /run/secrets)",
      }
    else if has_peer_map && !has_iroh_key then
      'Error {
        message = "aspen-vault peer_map_file requires iroh_key_file (--peer-map requires --iroh-key-file)",
      }
    else if has_peer_map && credentials.is_forbidden_secret_path cfg.peer_map_file then
      'Error {
        message = "aspen-vault peer_map_file rejects raw /run/secrets paths",
      }
    else if has_peer_map && credentials.has_path_traversal cfg.peer_map_file then
      'Error { message = "aspen-vault peer_map_file rejects path traversal '..'" }
    else if has_peer_map && !(credentials.is_valid_non_store_secret_path cfg.peer_map_file) then
      'Error {
        message = "aspen-vault peer_map_file must be a non-store absolute path",
      }
    else if has_iroh_listen && !has_iroh_key then
      'Error {
        message = "aspen-vault iroh_listen requires iroh_key_file",
      }
    else if has_iroh_listen && !(is_valid_socket_addr cfg.iroh_listen) then
      'Error {
        message = "aspen-vault invalid iroh_listen '%{std.to_string cfg.iroh_listen}': expected IPv4:port or [IPv6]:port with port 1..=65535",
      }
    else if has_iroh_enabled && !(std.is_bool cfg.iroh_enabled) then
      'Error { message = "aspen-vault iroh_enabled must be a Bool" }
    else if has_iroh_alpn && !(is_alpn_id cfg.iroh_alpn) then
      'Error {
        message = "aspen-vault invalid iroh_alpn '%{std.to_string cfg.iroh_alpn}': expected /onix/<service>/<version>",
      }
    else if has_iroh_port && !(is_valid_port cfg.iroh_port) then
      'Error {
        message = "aspen-vault invalid iroh_port '%{std.to_string cfg.iroh_port}': expected integer port 1..=65535",
      }
    else if has_iroh_fleet_registry && credentials.is_forbidden_secret_path cfg.iroh_fleet_registry then
      'Error { message = "aspen-vault iroh_fleet_registry rejects raw /run/secrets paths" }
    else if has_iroh_fleet_registry && credentials.has_path_traversal cfg.iroh_fleet_registry then
      'Error { message = "aspen-vault iroh_fleet_registry rejects path traversal '..'" }
    else if has_iroh_fleet_registry && !(credentials.is_valid_non_store_secret_path cfg.iroh_fleet_registry) then
      'Error { message = "aspen-vault iroh_fleet_registry must be a non-store absolute path" }
    else if iroh_transport_enabled && has_lan_interface && cfg.lan_interface == "tailscale0" then
      'Error { message = "aspen-vault forbids tailscale0 as lan_interface when Iroh firewall is enabled" }
    else if listen_is_direct_lan && !has_lan_interface then
      'Error { message = "aspen-vault direct-LAN RFC1918 listen_addr requires lan_interface to scope the TCP firewall rule" }
    else if listen_is_direct_lan && cfg.lan_interface == "tailscale0" then
      'Error { message = "aspen-vault direct-LAN RFC1918 listen_addr forbids tailscale0 as lan_interface" }
    else if http_sources_check != 'Ok then
      http_sources_check
    else if listen_is_direct_lan && !has_http_allowed_sources && std.array.length replication_peers_list == 0 then
      'Error { message = "aspen-vault direct-LAN RFC1918 listen_addr requires http_allowed_sources or non-empty replication_peers to derive exact /32 host allowlist (broad /24 subnets are forbidden)" }
    else if has_replication_enable && !(std.is_bool cfg.replication_enable) then
      'Error { message = "aspen-vault replication_enable must be a Bool" }
    else if replication_peers_check != 'Ok then
      replication_peers_check
    else if replication_enabled && !iroh_transport_enabled then
      'Error { message = "aspen-vault replication_enable requires iroh_enabled = true (direct-LAN Iroh replication)" }
    else if replication_enabled && std.array.length replication_peers_list == 0 then
      'Error { message = "aspen-vault replication_enable requires at least one peer in replication_peers" }
    else if replication_enabled && !has_iroh_key then
      'Error { message = "aspen-vault replication_enable requires iroh_key_file or iroh_key_source so VaultIrohServer actually starts" }
    else if replication_enabled && !has_iroh_listen then
      'Error { message = "aspen-vault replication_enable requires iroh_listen (<direct-lan-ipv4>:<port>) so VaultIrohServer binds direct LAN UDP" }
    else if replication_enabled && !(fleet.is_direct_lan_ipv4 iroh_listen_ipv4) then
      'Error { message = "aspen-vault replication_enable requires iroh_listen on an RFC1918 direct LAN IPv4 address (Tailscale 100.64.0.0/10 and 0.0.0.0 are forbidden)" }
    else if replication_enabled && extract_socket_port cfg.iroh_listen != effective_iroh_port then
      'Error {
        message = "aspen-vault iroh_listen port (%{std.to_string (extract_socket_port cfg.iroh_listen)}) must match iroh_port (%{std.to_string effective_iroh_port})",
      }
    else if has_self_endpoint_id && !(fleet.is_lower_hex64 cfg.self_endpoint_id) then
      'Error { message = "aspen-vault self_endpoint_id must be a 64-character lowercase hex Ed25519 key" }
    else if has_self_endpoint_id && std.array.any (fun p => p.endpoint_id == cfg.self_endpoint_id) replication_peers_list then
      'Error { message = "aspen-vault self_endpoint_id must not duplicate a remote peer endpoint_id in replication_peers" }
    else if extra_peers_check != 'Ok then
      extra_peers_check
    else if has_kek_peer_quorum && (!(std.is_number cfg.kek_peer_quorum) || !(std.number.is_integer cfg.kek_peer_quorum)) then
      'Error { message = "aspen-vault kek_peer_quorum must be a natural integer" }
    else if has_kek_peer_quorum && cfg.kek_peer_quorum < 2 then
      'Error { message = "aspen-vault kek_peer_quorum must be >= 2 for threshold peer unsealing" }
    else if has_kek_peer_quorum && cfg.kek_peer_quorum > (std.array.length replication_peers_list + 1) then
      'Error {
        message = "aspen-vault kek_peer_quorum (%{std.to_string cfg.kek_peer_quorum}) exceeds total cluster size (%{std.to_string (std.array.length replication_peers_list + 1)} = replication_peers + 1)",
      }
    else if has_lease_rotation_enable && !(std.is_bool cfg.lease_rotation_enable) then
      'Error { message = "aspen-vault lease_rotation_enable must be a Bool" }
    else if has_lease_rotation_schedule && !(disk_headroom.is_valid_schedule cfg.lease_rotation_schedule) then
      'Error {
        message = "aspen-vault invalid lease_rotation_schedule '%{std.to_string cfg.lease_rotation_schedule}': must be a valid systemd OnCalendar expression",
      }
    else if cfg.tasks_max <= 0 then
      'Error { message = "aspen-vault tasks_max must be positive" }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/aspen-vault",
        description = "Native OnixOS Aspen Vault Authority daemon (`aspen-vault.service`) running standalone minimal-TCB `aspen-vault serve` (or legacy `molten vault serve`) with envelope encryption, dedicated unprivileged user, and strict systemd hardening.",
        categories = ["security", "secrets", "vault", "aspen"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Native OnixOS systemd-host Aspen Vault Authority service unit (`aspen-vault.service`).",
          },
        ],
      },
      packages = [
        "molten",
      ],
      roles.host = {
        aspen_vault_bin
          | doc "Optional pinned Nix store path to the standalone minimal-TCB `aspen-vault` binary (`/nix/store/<hash>-aspen-vault-.../bin/aspen-vault`). When set, ExecStart runs `<aspen_vault_bin> serve ...` without `vault` subcommand and installs only that store root instead of `molten`."
          | StandaloneVaultBin
          | optional,
        user
          | doc "Dedicated unprivileged system user owning state_dir and running aspen-vault.service."
          | onix.UnixName
          | default
          = "aspen-vault",
        group
          | doc "Dedicated system group owning state_dir."
          | onix.UnixName
          | default
          = "aspen-vault",
        listen_addr
          | doc "HTTP listen socket address for `/v1/secrets/*` (default loopback-only `127.0.0.1:8443`)."
          | SocketAddr
          | default
          = "127.0.0.1:8443",
        kek_file
          | doc "Optional absolute non-store path to the 32-byte raw or 64-char hex Cluster KEK file (defaults to /var/lib/aspen-vault/kek.key when kek_source and kek_shares are unset; mutually exclusive with kek_shares; rejects /nix/store and /run/secrets)."
          | HostKeyPath
          | optional,
        kek_source
          | doc "Optional typed CredentialSource ADT ('LocalFile, 'Artifact, or 'Socket) for the Cluster KEK; takes precedence over kek_file when set (mutually exclusive with kek_shares)."
          | credentials.CredentialSource
          | optional,
        kek_shares
          | doc "Optional JSON-serializable array of >= 2 absolute non-store paths to Shamir GF(256) KEK share JSON files (mutually exclusive with kek_file and kek_source; emits --kek-shares <p1>,<p2>,... and LoadCredential=kek-share-1:<p1> ...)."
          | Array HostKeyPath
          | optional,
        uki_policy_file
          | doc "Optional JSON-serializable absolute non-store path to an ApprovedUkiPolicy JSON file enforcing measured UKI BLAKE3 boot hashes per machine (emits --uki-policy <path>)."
          | HostKeyPath
          | optional,
        state_dir
          | doc "Durable non-store directory storing encrypted envelopes, ACLs, revocations, and audit log."
          | StateDirPath
          | default
          = "/var/lib/aspen-vault",
        iroh_key_file
          | doc "Optional absolute non-store path to the 32-byte raw or 64-char hex Ed25519 Iroh secret key (enables `/onix/secrets/1`)."
          | credentials.NonStoreSecretPath
          | optional,
        iroh_key_source
          | doc "Optional typed CredentialSource ADT ('LocalFile, 'Artifact, or 'Socket) for the Ed25519 Iroh secret key; takes precedence over iroh_key_file when set."
          | credentials.CredentialSource
          | optional,
        peer_map_file
          | doc "Optional absolute non-store path to JSON mapping Iroh Ed25519 EndpointIds to logical machine names (requires iroh_key_file)."
          | credentials.NonStoreSecretPath
          | optional,
        iroh_listen
          | doc "Optional explicit UDP bind address for the Iroh `/onix/secrets/1` endpoint (requires iroh_key_file)."
          | SocketAddr
          | optional,
        iroh_enabled
          | doc "Enable EndpointId-ready Iroh QUIC transport configuration (/etc/aspen-vault/iroh-transport.json) and LAN UDP firewall rule for iroh_port (default true)."
          | Bool
          | default
          = true,
        iroh_alpn
          | doc "Canonical Onix Iroh QUIC ALPN for Aspen Vault Authority transport (default /onix/vault/1)."
          | AlpnId
          | default
          = "/onix/vault/1",
        iroh_port
          | doc "LAN UDP port opened for Aspen Vault Iroh QUIC transport when iroh_enabled = true (default 8444)."
          | onix.Port
          | default
          = 8444,
        iroh_fleet_registry
          | doc "Non-store absolute path to the canonical Iroh fleet EndpointId allowlist JSON (default /etc/kiln/iroh-fleet.json)."
          | HostKeyPath
          | default
          = "/etc/kiln/iroh-fleet.json",
        lan_interface
          | doc "Optional physical LAN interface name (e.g. enp191s0) scoping Iroh UDP and direct-LAN HTTP firewall rules."
          | onix.NonEmptyString
          | optional,
        http_allowed_sources
          | doc "Optional explicit list of exact /32 RFC1918 host IPv4 addresses permitted to reach a direct-LAN HTTP listen_addr (when unset, derived from replication_peers lan_ipv4 + self listen_addr IPv4; rejects /24 CIDRs, Tailscale 100.64.0.0/10, and 0.0.0.0)."
          | Array fleet.DirectLanIpv4
          | optional,
        self_endpoint_id
          | doc "Optional 64-character lowercase hex Ed25519 EndpointId served by iroh_key_file (e.g. matching /var/lib/kiln-fleet/iroh-secret.key and iroh-fleet kiln_endpoint_id) for cross-host endpoint-to-key audit and peer-map emission."
          | fleet.LowerHex64
          | optional,
        replication_enable
          | doc "Enable multi-node direct-LAN Iroh Vault replication policy (/etc/aspen-vault/replication-policy.json) and peer quorum validation (default false)."
          | Bool
          | default
          = false,
        replication_peers
          | doc "Direct-LAN Iroh Vault replication peers (RFC1918 IPv4 + 64-hex Ed25519 EndpointId + UDP vault_port; rejects Tailscale CGNAT 100.64.0.0/10 and 0.0.0.0)."
          | Array ReplicationPeer
          | default
          = [],
        extra_peers
          | doc "Optional additional 64-lowercase-hex Ed25519 endpoint_id -> logical peer/user slug (^[a-z][a-z0-9_-]{0,63}$) entries merged cleanly into /etc/aspen-vault/peer-map.json (e.g. per-user keys like 'brittonr-aspen3' without granting root host identity; rejects collisions with replication_peers or host endpoints)."
          | { _ : PeerMachineName }
          | default
          = {},
        kek_peer_quorum
          | doc "Optional Shamir peer-unseal quorum threshold (k-of-n, e.g. 3 for 3-of-5; validated >= 2 and <= replication_peers.length + 1 when set)."
          | std.number.Nat
          | optional,
        lease_rotation_enable
          | doc "Enable periodic ephemeral lease rotation via hardened aspen-vault-rotate.timer + aspen-vault-rotate.service (default false)."
          | Bool
          | default
          = false,
        lease_rotation_schedule
          | doc "Systemd OnCalendar schedule for aspen-vault-rotate.timer (default 'hourly')."
          | disk_headroom.SystemdCalendar
          | default
          = "hourly",
        memory_max
          | doc "Bounded systemd cgroup MemoryMax limit."
          | onix.NonEmptyString
          | default
          = "256M",
        tasks_max
          | doc "Bounded systemd cgroup TasksMax limit."
          | onix.PositiveInteger
          | default
          = 64,
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _validated =
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let has_kek_file = std.record.has_field "kek_file" cfg in
      let has_kek_source = std.record.has_field "kek_source" cfg in
      let has_kek_shares = std.record.has_field "kek_shares" cfg in
      let has_uki_policy = std.record.has_field "uki_policy_file" cfg in
      let effective_kek_file =
        if has_kek_file then
          cfg.kek_file
        else
          "/var/lib/aspen-vault/kek.key"
      in
      let kek_share_entries =
        if has_kek_shares then
          std.array.generate
            (fun i =>
              let idx = i + 1 in
              let share_path = std.array.at i cfg.kek_shares in
              {
                key = "01-kek-share-%{pad3 idx}",
                source = credentials.source_from_path "kek-share-%{std.to_string idx}" share_path,
              }
            )
            (std.array.length cfg.kek_shares)
        else
          []
      in
      let resolved_kek_source =
        if has_kek_shares then
          null
        else if has_kek_source then
          cfg.kek_source | credentials.CredentialSource
        else
          credentials.source_from_path "kek" effective_kek_file
      in
      let has_iroh_source = std.record.has_field "iroh_key_source" cfg in
      let has_iroh_file = std.record.has_field "iroh_key_file" cfg in
      let has_iroh_key = has_iroh_source || has_iroh_file in
      let resolved_iroh_source =
        if has_iroh_source then
          cfg.iroh_key_source | credentials.CredentialSource
        else if has_iroh_file then
          credentials.source_from_path "iroh-key" cfg.iroh_key_file
        else
          null
      in
      let has_peer_map = std.record.has_field "peer_map_file" cfg in
      let has_iroh_listen = std.record.has_field "iroh_listen" cfg in
      let has_self_endpoint_id = std.record.has_field "self_endpoint_id" cfg in
      let has_nonempty_extra_peers =
        std.record.has_field "extra_peers" cfg
        && std.is_record cfg.extra_peers
        && std.array.length (std.record.fields cfg.extra_peers) > 0
      in
      let auto_emit_peer_map = (cfg.replication_enable || has_nonempty_extra_peers) && !has_peer_map in
      let effective_peer_map_file =
        if has_peer_map then
          cfg.peer_map_file
        else if auto_emit_peer_map then
          "/etc/aspen-vault/peer-map.json"
        else
          null
      in
      let has_effective_peer_map = effective_peer_map_file != null in
      let kek_credential_sources =
        if has_kek_shares then
          kek_share_entries
          |> std.array.map (fun e => { field = e.key, value = e.source })
          |> std.record.from_array
        else
          {
            "01-kek" = resolved_kek_source,
          }
      in
      let credential_sources =
        kek_credential_sources
        & (if has_iroh_key then { "02-iroh-key" = resolved_iroh_source } else {})
      in
      let bound_sources = credentials.bind_sources onix credential_sources in
      let kek_cli_args =
        if has_kek_shares then
          let share_paths =
            kek_share_entries
            |> std.array.map (fun e => exec_path_of e.source)
            |> std.string.join ","
          in
          ["--kek-shares", shell_arg share_paths]
        else
          ["--kek-file", shell_arg (exec_path_of resolved_kek_source)]
      in
      let has_aspen_vault_bin = std.record.has_field "aspen_vault_bin" cfg in
      let exec_prefix =
        if has_aspen_vault_bin then
          [cfg.aspen_vault_bin, "serve"]
        else
          ["%{p.molten}/bin/molten", "vault", "serve"]
      in
      let host_packages =
        if has_aspen_vault_bin then
          [store_root_of_bin cfg.aspen_vault_bin]
        else
          [p.molten]
      in
      let exec_start_args =
        exec_prefix
        @ [
          "--listen",
          shell_arg cfg.listen_addr,
        ]
        @ kek_cli_args
        @ [
          "--state-dir",
          shell_arg cfg.state_dir,
        ]
        @ (if has_uki_policy then ["--uki-policy", shell_arg cfg.uki_policy_file] else [])
        @ (if has_iroh_key then ["--iroh-key-file", shell_arg (exec_path_of resolved_iroh_source)] else [])
        @ (if has_effective_peer_map then ["--peer-map", shell_arg effective_peer_map_file] else [])
        @ (if has_iroh_listen then ["--iroh-listen", shell_arg cfg.iroh_listen] else [])
      in
      let is_tailscale_socket_addr = fun addr =>
        std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\\." addr
      in
      let uses_tailscale_bind =
        is_tailscale_socket_addr cfg.listen_addr
        || (has_iroh_listen && is_tailscale_socket_addr cfg.iroh_listen)
      in
      let base_deps =
        ["network-online.target"]
        @ (if uses_tailscale_bind then ["tailscaled.service"] else [])
      in
      let load_credentials = bound_sources.load_credentials in
      let unit_ordering =
        credentials.socket_unit_ordering
          (if bound_sources.needs_socket_unit then 'socket else 'artifact)
          base_deps
          base_deps
      in
      let kek_ro_paths =
        if has_kek_shares then
          kek_share_entries |> std.array.flat_map (fun e => ro_paths_of cfg.state_dir e.source)
        else
          ro_paths_of cfg.state_dir resolved_kek_source
      in
      let ro_paths =
        kek_ro_paths
        @ (if has_uki_policy && !(is_under_dir cfg.state_dir cfg.uki_policy_file) then [cfg.uki_policy_file] else [])
        @ (if has_iroh_key then ro_paths_of cfg.state_dir resolved_iroh_source else [])
        @ (if has_effective_peer_map && !(is_under_dir cfg.state_dir effective_peer_map_file) then [effective_peer_map_file] else [])
      in
      let ro_paths_opt =
        if std.array.length ro_paths > 0 then { ReadOnlyPaths = ro_paths } else {}
      in
      let state_dir_opts =
        if cfg.state_dir == "/var/lib/aspen-vault" then
          {
            StateDirectory = "aspen-vault",
            StateDirectoryMode = "0700",
          }
        else
          {}
      in
      let iroh_transport_enabled = cfg.iroh_enabled in
      let address_families =
        if has_iroh_key || iroh_transport_enabled then
          ["AF_INET", "AF_INET6", "AF_UNIX", "AF_NETLINK"]
        else
          ["AF_INET", "AF_INET6", "AF_UNIX"]
      in
      let artifacts_out =
        if bound_sources.artifacts == {} then
          {}
        else
          { artifacts = bound_sources.artifacts }
      in
      let has_kek_peer_quorum = std.record.has_field "kek_peer_quorum" cfg in
      let normalized_replication_peers =
        cfg.replication_peers
        |> std.array.map (fun peer =>
          let port = if std.record.has_field "vault_port" peer then peer.vault_port else 8444 in
          {
            host = peer.host,
            lan_ipv4 = peer.lan_ipv4,
            endpoint_id = peer.endpoint_id,
            vault_port = port,
            endpoint = "iroh://%{peer.endpoint_id}@%{peer.lan_ipv4}:%{std.to_string port}",
          }
        )
      in
      let base_peer_map_entries =
        (
          normalized_replication_peers
          |> std.array.map (fun p => { field = p.endpoint_id, value = p.host })
        )
        @ (if has_self_endpoint_id then [{ field = cfg.self_endpoint_id, value = args.machine_name }] else [])
      in
      let base_peer_keys = base_peer_map_entries |> std.array.map (fun e => e.field) in
      let extra_peer_map_entries =
        if has_nonempty_extra_peers then
          std.record.to_array cfg.extra_peers
          |> std.array.filter (fun e => !(std.array.elem e.field base_peer_keys))
        else
          []
      in
      let peer_map_entries = base_peer_map_entries @ extra_peer_map_entries in
      let peer_map_file_out =
        if auto_emit_peer_map then
          {
            "aspen-vault/peer-map.json" = {
              text =
                std.serialize 'Json {
                  peers = std.record.from_array peer_map_entries,
                }
                ++ "\n",
              mode = "0444",
              user = "root",
              group = "root",
            },
          }
        else
          {}
      in
      let replication_policy_json =
        std.serialize 'Json {
          schema = "aspen.vault-replication-policy.v1",
          enabled = cfg.replication_enable,
          machine = args.machine_name,
          self_endpoint_id = if has_self_endpoint_id then cfg.self_endpoint_id else null,
          iroh_key_file = if has_iroh_file then cfg.iroh_key_file else null,
          iroh_listen = if has_iroh_listen then cfg.iroh_listen else null,
          peer_map_file = effective_peer_map_file,
          transport_underlay = "direct-lan-iroh",
          tailscale_forbidden = true,
          alpn = cfg.iroh_alpn,
          udp_port = cfg.iroh_port,
          cluster_size = std.array.length normalized_replication_peers + 1,
          kek_peer_quorum = if has_kek_peer_quorum then cfg.kek_peer_quorum else null,
          lease_rotation = {
            enable = cfg.lease_rotation_enable,
            schedule = cfg.lease_rotation_schedule,
          },
          peers = normalized_replication_peers,
        }
        ++ "\n"
      in
      let iroh_transport_file =
        if iroh_transport_enabled then
          {
            "aspen-vault/iroh-transport.json".text =
              std.serialize 'Json {
                schema = "onix.aspen-vault.iroh-transport.v1",
                enabled = true,
                machine = args.machine_name,
                self_endpoint_id = if has_self_endpoint_id then cfg.self_endpoint_id else null,
                alpn = cfg.iroh_alpn,
                udp_port = cfg.iroh_port,
                endpoint_id_allowlist_path = cfg.iroh_fleet_registry,
                iroh_fleet_registry = cfg.iroh_fleet_registry,
                peer_map_file = effective_peer_map_file,
                iroh_listen = if has_iroh_listen then cfg.iroh_listen else null,
              }
              ++ "\n",
          }
        else
          {}
      in
      let vault_files =
        {
          "aspen-vault/replication-policy.json".text = replication_policy_json,
        }
        & iroh_transport_file
        & peer_map_file_out
      in
      # Rotate due secrets through the running daemon's loopback HTTP API
      # (`aspen-vault rotate-due --server http://<listen_addr> --json`) so
      # rotation serializes safely inside VaultAuthorityService without raw
      # concurrent writes to state_dir or extra KEK exposure.
      let exec_rotate_args =
        (
          if has_aspen_vault_bin then
            [cfg.aspen_vault_bin, "rotate-due"]
          else
            ["%{p.molten}/bin/molten", "vault", "rotate-due"]
        )
        @ [
          "--server",
          shell_arg "http://%{cfg.listen_addr}",
          "--json",
        ]
      in
      let rotate_units =
        if cfg.lease_rotation_enable then
          {
            "aspen-vault-rotate.service" = {
              sections = {
                Unit = {
                  Description = "Aspen Vault ephemeral lease rotation via local daemon API",
                  After = ["aspen-vault.service"],
                  Requires = ["aspen-vault.service"],
                },
                Service = {
                  Type = "oneshot",
                  User = cfg.user,
                  Group = cfg.group,
                  ExecStart = std.string.join " " exec_rotate_args,
                  UMask = "0077",
                  NoNewPrivileges = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  PrivateTmp = "true",
                  PrivateDevices = "true",
                  ProtectClock = "true",
                  ProtectHostname = "true",
                  ProtectKernelTunables = "true",
                  ProtectKernelModules = "true",
                  ProtectKernelLogs = "true",
                  ProtectControlGroups = "true",
                  LockPersonality = "true",
                  MemoryDenyWriteExecute = "true",
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  RestrictSUIDSGID = "true",
                  RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
                  InaccessiblePaths = ["/run/secrets"],
                  SystemCallArchitectures = "native",
                  SystemCallFilter = ["@system-service", "~@privileged"],
                  MemoryMax = cfg.memory_max,
                  TasksMax = std.to_string cfg.tasks_max,
                },
              },
            },
            "aspen-vault-rotate.timer" = {
              sections = {
                Unit = {
                  Description = "Periodic Aspen Vault ephemeral lease rotation (%{cfg.lease_rotation_schedule})",
                },
                Timer = {
                  OnCalendar = cfg.lease_rotation_schedule,
                  Persistent = "true",
                  RandomizedDelaySec = "60s",
                  Unit = "aspen-vault-rotate.service",
                },
              },
              wanted_by = ["timers.target"],
            },
          }
        else
          {}
      in
      let listen_udp_ports =
        if iroh_transport_enabled && has_iroh_listen then
          [extract_socket_port cfg.iroh_listen]
        else
          []
      in
      let iroh_udp_ports =
        if iroh_transport_enabled && !(std.array.elem cfg.iroh_port listen_udp_ports) then
          listen_udp_ports @ [cfg.iroh_port]
        else
          listen_udp_ports
      in
      let listen_ipv4 =
        if std.string.is_match "^[0-9.]+:[1-9][0-9]{0,4}$" cfg.listen_addr then
          std.array.at 0 (std.string.split ":" cfg.listen_addr)
        else
          ""
      in
      let resolved_http_allowed_sources =
        if std.record.has_field "http_allowed_sources" cfg then
          cfg.http_allowed_sources |> fleet.dedup_strings |> std.array.sort std.string.compare
        else if fleet.is_direct_lan_ipv4 listen_ipv4 then
          ((cfg.replication_peers |> std.array.map (fun p => p.lan_ipv4)) @ [listen_ipv4])
          |> fleet.dedup_strings
          |> std.array.sort std.string.compare
        else
          []
      in
      let direct_lan_http_rules =
        if fleet.is_direct_lan_ipv4 listen_ipv4 && std.record.has_field "lan_interface" cfg then
          let saddr_set = "{ %{std.string.join ", " resolved_http_allowed_sources} }" in
          [
            "iifname \"%{cfg.lan_interface}\" ip saddr %{saddr_set} tcp dport %{std.to_string (extract_socket_port cfg.listen_addr)} counter accept comment \"aspen-vault direct-LAN HTTP\"",
          ]
        else
          []
      in
      let extra_input_rules_opt =
        if std.array.length direct_lan_http_rules > 0 then
          { extra_input_rules = direct_lan_http_rules }
        else
          {}
      in
      let firewall_out =
        (
          if std.array.length iroh_udp_ports > 0 then
            if std.record.has_field "lan_interface" cfg then
              {
                allowed_tcp_ports = [],
                allowed_udp_ports = [],
                interfaces."%{cfg.lan_interface}" = {
                  allowed_tcp_ports = [],
                  allowed_udp_ports = iroh_udp_ports,
                },
              }
            else
              {
                allowed_tcp_ports = [],
                allowed_udp_ports = iroh_udp_ports,
              }
          else
            {
              allowed_tcp_ports = [],
              allowed_udp_ports = [],
            }
        )
        & extra_input_rules_opt
      in
      {
        output =
          {
            host = {
              packages = host_packages,
              users."%{cfg.user}" = {
                group = cfg.group,
                home = cfg.state_dir,
                description = "Aspen Vault Authority daemon",
              },
              groups."%{cfg.group}" = {},
              tmpfiles = [
                "d %{cfg.state_dir} 0700 %{cfg.user} %{cfg.group} -",
                "Z %{cfg.state_dir} - %{cfg.user} %{cfg.group} -",
              ],
              files = vault_files,
              units =
                {
                  "aspen-vault.service" = {
                    sections = {
                      Unit = {
                        Description = "Aspen Vault Authority (%{cfg.listen_addr})",
                        After = unit_ordering.After,
                        Wants = unit_ordering.Wants,
                      },
                      Service =
                        {
                          Type = "simple",
                          User = cfg.user,
                          Group = cfg.group,
                          WorkingDirectory = cfg.state_dir,
                          ExecStart = std.string.join " " exec_start_args,
                          LoadCredential = load_credentials,
                          ReadWritePaths = [cfg.state_dir],
                          UMask = "0077",
                          NoNewPrivileges = "true",
                          ProtectSystem = "strict",
                          ProtectHome = "true",
                          PrivateTmp = "true",
                          PrivateDevices = "true",
                          ProtectClock = "true",
                          ProtectHostname = "true",
                          ProtectKernelTunables = "true",
                          ProtectKernelModules = "true",
                          ProtectKernelLogs = "true",
                          ProtectControlGroups = "true",
                          LockPersonality = "true",
                          MemoryDenyWriteExecute = "true",
                          RestrictNamespaces = "true",
                          RestrictRealtime = "true",
                          RestrictSUIDSGID = "true",
                          RestrictAddressFamilies = address_families,
                          InaccessiblePaths = ["/run/secrets"],
                          SystemCallArchitectures = "native",
                          SystemCallFilter = ["@system-service", "~@privileged"],
                          MemoryMax = cfg.memory_max,
                          TasksMax = std.to_string cfg.tasks_max,
                          Restart = "always",
                          RestartSec = "2s",
                        }
                        & state_dir_opts
                        & ro_paths_opt,
                    },
                    wanted_by = ["multi-user.target"],
                  },
                }
                & rotate_units,
              firewall = firewall_out,
            },
          }
          & artifacts_out,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        molten = "/nix/store/00000000000000000000000000000000-molten",
      }
      in
      let run_output = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "aspen-vault",
              role_name = 'host,
              instance_name = "aspen-vault",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let local_out = run_output "aspen1" {} in
      let local_host = local_out.host | onix.host.HostOutput in
      let local_svc = local_host.units."aspen-vault.service" in
      let local_repl_policy =
        std.deserialize 'Json local_host.files."aspen-vault/replication-policy.json".text
      in
      let five_node_remote_peers = [
        {
          host = "britton-desktop",
          lan_ipv4 = "192.168.1.252",
          endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
        },
        {
          host = "aspen3",
          lan_ipv4 = "192.168.1.132",
          endpoint_id = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b",
          vault_port = 8444,
        },
        {
          host = "aspen2",
          lan_ipv4 = "192.168.1.130",
          endpoint_id = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa",
          vault_port = 8444,
        },
        {
          host = "britton-mac-pro",
          lan_ipv4 = "192.168.1.52",
          endpoint_id = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846",
          vault_port = 8444,
        },
      ]
      in
      let standalone_store = "/nix/store/00000000000000000000000000000000-aspen-vault-0.1.0-263b775cc" in
      let standalone_bin = "%{standalone_store}/bin/aspen-vault" in
      let replicated_5node_settings = {
        aspen_vault_bin = standalone_bin,
        listen_addr | force = "127.0.0.1:8443",
        lan_interface = "enp191s0",
        iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
        iroh_listen = "192.168.1.239:8444",
        self_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
        replication_enable | force = true,
        replication_peers | force = five_node_remote_peers,
        kek_peer_quorum = 3,
        lease_rotation_enable | force = true,
        lease_rotation_schedule | force = "*-*-* *:00:00",
      }
      in
      let replicated_5node_out = run_output "aspen1" replicated_5node_settings in
      let user_ep = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" in
      let replicated_with_user_out =
        run_output
          "aspen1"
          (
            replicated_5node_settings
            & {
              extra_peers | force = { "%{user_ep}" = "brittonr-aspen3" },
            }
          )
      in
      let replicated_with_user_host = replicated_with_user_out.host | onix.host.HostOutput in
      let replicated_with_user_peer_map =
        std.deserialize 'Json replicated_with_user_host.files."aspen-vault/peer-map.json".text
      in
      let standalone_extra_peers_out =
        run_output
          "aspen3"
          {
            iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
            extra_peers | force = { "%{user_ep}" = "brittonr-aspen3" },
          }
      in
      let standalone_extra_peers_host = standalone_extra_peers_out.host | onix.host.HostOutput in
      let standalone_extra_peers_map =
        std.deserialize 'Json standalone_extra_peers_host.files."aspen-vault/peer-map.json".text
      in
      let replicated_5node_host = replicated_5node_out.host | onix.host.HostOutput in
      let replicated_5node_svc = replicated_5node_host.units."aspen-vault.service" in
      let replicated_5node_policy_raw = replicated_5node_host.files."aspen-vault/replication-policy.json".text in
      let replicated_5node_policy = std.deserialize 'Json replicated_5node_policy_raw in
      let replicated_5node_peer_map = std.deserialize 'Json replicated_5node_host.files."aspen-vault/peer-map.json".text in
      let replicated_rotate_svc = replicated_5node_host.units."aspen-vault-rotate.service" in
      let replicated_rotate_timer = replicated_5node_host.units."aspen-vault-rotate.timer" in
      let direct_lan_http_out =
        run_output
          "aspen1"
          (
            (std.record.remove "listen_addr" replicated_5node_settings)
            & {
              listen_addr | force = "192.168.1.239:8443",
            }
          )
      in
      let direct_lan_http_host = direct_lan_http_out.host | onix.host.HostOutput in
      let standalone_out =
        run_output
          "aspen2"
          {
            aspen_vault_bin = standalone_bin,
          }
      in
      let standalone_host = standalone_out.host | onix.host.HostOutput in
      let standalone_svc = standalone_host.units."aspen-vault.service" in
      let standalone_iroh_out =
        run_output
          "aspen1"
          {
            aspen_vault_bin = standalone_bin,
            listen_addr | force = "100.100.103.95:8443",
            iroh_key_file = "/etc/aspen-vault/iroh.key",
            peer_map_file = "/etc/aspen-vault/peers.json",
            iroh_listen = "192.168.1.239:9422",
          }
      in
      let standalone_iroh_host = standalone_iroh_out.host | onix.host.HostOutput in
      let standalone_iroh_svc = standalone_iroh_host.units."aspen-vault.service" in
      let iroh_out =
        run_output
          "aspen1"
          {
            listen_addr | force = "127.0.0.1:18443",
            kek_file | force = "/etc/aspen-vault/kek.key",
            iroh_key_file = "/etc/aspen-vault/iroh.key",
            peer_map_file = "/etc/aspen-vault/peers.json",
            iroh_listen = "192.168.1.239:9422",
            lan_interface = "enp191s0",
          }
      in
      let iroh_host = iroh_out.host | onix.host.HostOutput in
      let iroh_svc = iroh_host.units."aspen-vault.service" in
      let artifact_out =
        run_output
          "aspen1"
          {
            kek_file | force = "/run/artifacts/aspen-vault/kek.key",
          }
      in
      let adt_local_out =
        run_output
          "aspen1"
          {
            kek_source = 'LocalFile {
              credential = "kek",
              path = "/var/lib/aspen-vault/kek.key",
            },
          }
      in
      let adt_local_host = adt_local_out.host | onix.host.HostOutput in
      let adt_local_svc = adt_local_host.units."aspen-vault.service" in
      let adt_artifact_out =
        run_output
          "aspen1"
          {
            kek_source = 'Artifact {
              artifact = "aspen-vault",
              file = "kek.key",
              credential = "kek",
            },
            iroh_key_source = 'Artifact {
              artifact = "aspen-vault",
              file = "iroh.key",
              credential = "iroh-key",
            },
          }
      in
      let adt_artifact_host = adt_artifact_out.host | onix.host.HostOutput in
      let adt_artifact_svc = adt_artifact_host.units."aspen-vault.service" in
      let adt_socket_out =
        run_output
          "aspen1"
          {
            kek_source = 'Socket {
              credential = "kek",
            },
            iroh_key_source = 'Socket {
              credential = "iroh-key",
              socket = "/run/custom-creds/agent.sock",
            },
          }
      in
      let adt_socket_host = adt_socket_out.host | onix.host.HostOutput in
      let adt_socket_svc = adt_socket_host.units."aspen-vault.service" in
      let shamir_uki_settings = {
        aspen_vault_bin = standalone_bin,
        listen_addr | force = "127.0.0.1:8443",
        kek_shares = [
          "/etc/aspen-vault/share-1.json",
          "/etc/aspen-vault/share-3.json",
        ],
        uki_policy_file = "/etc/aspen-vault/uki-policy.json",
      }
      in
      let shamir_uki_out = run_output "aspen2" shamir_uki_settings in
      let shamir_uki_host = shamir_uki_out.host | onix.host.HostOutput in
      let shamir_uki_svc = shamir_uki_host.units."aspen-vault.service" in
      let iroh_transport_out =
        run_output
          "aspen1"
          {
            aspen_vault_bin = standalone_bin,
            iroh_enabled | force = true,
            lan_interface = "enp191s0",
          }
      in
      let iroh_transport_host = iroh_transport_out.host | onix.host.HostOutput in
      let iroh_transport_svc = iroh_transport_host.units."aspen-vault.service" in
      let iroh_transport_cfg =
        std.deserialize 'Json iroh_transport_host.files."aspen-vault/iroh-transport.json".text
      in
      let iroh_transport_unscoped_out =
        run_output
          "aspen3"
          {
            iroh_enabled | force = true,
            iroh_port | force = 8445,
          }
      in
      let iroh_transport_unscoped_host = iroh_transport_unscoped_out.host | onix.host.HostOutput in
      let plain_cfg = {
        user = "aspen-vault",
        group = "aspen-vault",
        listen_addr = "127.0.0.1:8443",
        kek_file = "/var/lib/aspen-vault/kek.key",
        state_dir = "/var/lib/aspen-vault",
        memory_max = "256M",
        tasks_max = 64,
      }
      in
      let plain_cfg_no_kek = std.record.remove "kek_file" plain_cfg in
      let creds_agent_mod = (import "onix-creds-agent.ncl") onix in
      let paired_vault_out =
        run_output
          "aspen2"
          {
            listen_addr | force = "127.0.0.1:8443",
            kek_source = 'LocalFile {
              credential = "kek",
              path = "/var/lib/aspen-vault/kek.key",
            },
          }
      in
      let paired_agent_mod_a = {
        vault_endpoints | force = ["http://127.0.0.1:8443"],
        sealing_key_file | force = "/var/lib/onix-creds-agent/sealing.key",
        mappings_map = {
          "vaultwarden_admin" = {
            unit = "vaultwarden.service",
            credential_name = "admin_token",
            scope = "machine:aspen2",
            artifact = "vaultwarden",
            file = "admin_token",
          },
        },
      }
      in
      let paired_agent_mod_b = {
        mappings_map = {
          "tailscale_auth" = {
            unit = "tailscaled-autoconnect.service",
            credential_name = "tailscale-auth-key",
            scope = "shared",
            artifact = "tailscale-br-tailnet",
            file = "auth_key",
          },
        },
      }
      in
      let paired_agent_out =
        (
          creds_agent_mod.impl (
            onix.testing.mock_args {
              service = "onix-creds-agent",
              role_name = 'host,
              instance_name = "onix-creds-agent",
              machine_name = "aspen2",
              settings = creds_agent_mod.interface.roles.host & paired_agent_mod_a & paired_agent_mod_b,
              packages = {
                "onix-creds-agent" = "/nix/store/00000000000000000000000000000000-onix-creds-agent",
              },
            }
          )
        ).output
      in
      let paired_agent_host = paired_agent_out.host | onix.host.HostOutput in
      let paired_agent_cfg = std.deserialize 'Json paired_agent_host.files."onix-creds-agent/config.json".text in
      let paired_combined_out = {
        host = {
          units = paired_vault_out.host.units & paired_agent_out.host.units,
          files = paired_agent_out.host.files,
        },
      }
      in
      [
        # Positive: default local KEK emits hardened aspen-vault.service with zero Clan vars
        local_svc.wanted_by == ["multi-user.target"],
        local_svc.sections.Service.User == "aspen-vault",
        local_svc.sections.Service.Group == "aspen-vault",
        local_svc.sections.Service.StateDirectory == "aspen-vault",
        local_svc.sections.Service.StateDirectoryMode == "0700",
        local_svc.sections.Service.ExecStart
        == "/nix/store/00000000000000000000000000000000-molten/bin/molten vault serve --listen 127.0.0.1:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault",
        local_svc.sections.Service.LoadCredential == ["kek:/var/lib/aspen-vault/kek.key"],
        local_svc.sections.Service.ReadWritePaths == ["/var/lib/aspen-vault"],
        local_svc.sections.Service.NoNewPrivileges == "true",
        local_svc.sections.Service.ProtectSystem == "strict",
        local_svc.sections.Service.ProtectHome == "true",
        local_svc.sections.Service.PrivateTmp == "true",
        local_svc.sections.Service.PrivateDevices == "true",
        local_svc.sections.Service.MemoryDenyWriteExecute == "true",
        local_svc.sections.Service.InaccessiblePaths == ["/run/secrets"],
        local_svc.sections.Service.UMask == "0077",
        local_host.tmpfiles == [
          "d /var/lib/aspen-vault 0700 aspen-vault aspen-vault -",
          "Z /var/lib/aspen-vault - aspen-vault aspen-vault -",
        ],
        local_host.firewall.allowed_tcp_ports == [],
        local_host.firewall.allowed_udp_ports == [8444],
        std.record.has_field "aspen-vault/iroh-transport.json" local_host.files,
        !(std.record.has_field "artifacts" local_out),
        credentials.assert_no_dangling_credentials local_out,
        credentials.assert_zero_clan_vars local_out,

        # Positive: EndpointId-ready iroh_enabled = true emits /etc/aspen-vault/iroh-transport.json and LAN UDP firewall rule
        iroh_transport_cfg.schema == "onix.aspen-vault.iroh-transport.v1",
        iroh_transport_cfg.enabled == true,
        iroh_transport_cfg.machine == "aspen1",
        iroh_transport_cfg.alpn == "/onix/vault/1",
        iroh_transport_cfg.udp_port == 8444,
        iroh_transport_cfg.endpoint_id_allowlist_path == "/etc/kiln/iroh-fleet.json",
        iroh_transport_cfg.iroh_fleet_registry == "/etc/kiln/iroh-fleet.json",
        iroh_transport_host.firewall.interfaces.enp191s0.allowed_udp_ports == [8444],
        iroh_transport_host.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        iroh_transport_host.firewall.allowed_udp_ports == [],
        std.array.elem "AF_NETLINK" iroh_transport_svc.sections.Service.RestrictAddressFamilies,
        iroh_transport_unscoped_host.firewall.allowed_udp_ports == [8445],
        iroh_transport_unscoped_host.firewall.allowed_tcp_ports == [],
        credentials.assert_no_dangling_credentials iroh_transport_out,
        credentials.assert_zero_clan_vars iroh_transport_out,

        # Positive: Iroh mode with peer_map, ReadOnlyPaths, and LAN-scoped UDP firewall
        iroh_svc.sections.Service.ExecStart
        == "/nix/store/00000000000000000000000000000000-molten/bin/molten vault serve --listen 127.0.0.1:18443 --kek-file %d/kek --state-dir /var/lib/aspen-vault --iroh-key-file %d/iroh-key --peer-map /etc/aspen-vault/peers.json --iroh-listen 192.168.1.239:9422",
        iroh_svc.sections.Service.LoadCredential
        == ["kek:/etc/aspen-vault/kek.key", "iroh-key:/etc/aspen-vault/iroh.key"],
        iroh_svc.sections.Service.ReadOnlyPaths
        == ["/etc/aspen-vault/kek.key", "/etc/aspen-vault/iroh.key", "/etc/aspen-vault/peers.json"],
        std.array.elem "AF_NETLINK" iroh_svc.sections.Service.RestrictAddressFamilies,
        iroh_host.firewall.interfaces.enp191s0.allowed_udp_ports == [9422, 8444],
        iroh_host.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        credentials.assert_no_dangling_credentials iroh_out,
        credentials.assert_zero_clan_vars iroh_out,

        # Positive: /run/artifacts KEK wires output.artifacts cleanly
        artifact_out.artifacts."aspen-vault".files."kek.key".secret,
        credentials.assert_no_dangling_credentials artifact_out,

        # Positive: CredentialSource ADT 'LocalFile matches default local KEK with zero Clan vars
        adt_local_svc.sections.Service.ExecStart
        == "/nix/store/00000000000000000000000000000000-molten/bin/molten vault serve --listen 127.0.0.1:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault",
        adt_local_svc.sections.Service.LoadCredential == ["kek:/var/lib/aspen-vault/kek.key"],
        adt_local_svc.sections.Unit.After == ["network-online.target"],
        !(std.record.has_field "artifacts" adt_local_out),
        credentials.assert_no_dangling_credentials adt_local_out,
        credentials.assert_zero_clan_vars adt_local_out,

        # Positive: CredentialSource ADT 'Artifact wires both KEK and Iroh key artifacts cleanly
        adt_artifact_svc.sections.Service.ExecStart
        == "/nix/store/00000000000000000000000000000000-molten/bin/molten vault serve --listen 127.0.0.1:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault --iroh-key-file %d/iroh-key",
        adt_artifact_svc.sections.Service.LoadCredential
        == ["kek:/run/artifacts/aspen-vault/kek.key", "iroh-key:/run/artifacts/aspen-vault/iroh.key"],
        adt_artifact_out.artifacts."aspen-vault".files."kek.key".secret,
        adt_artifact_out.artifacts."aspen-vault".files."iroh.key".secret,
        credentials.assert_no_dangling_credentials adt_artifact_out,

        # Positive: CredentialSource ADT 'Socket binds via %d/<cred>, orders after onix-creds-agent.socket, zero Clan vars
        adt_socket_svc.sections.Service.ExecStart
        == "/nix/store/00000000000000000000000000000000-molten/bin/molten vault serve --listen 127.0.0.1:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault --iroh-key-file %d/iroh-key",
        adt_socket_svc.sections.Service.LoadCredential
        == ["kek:/run/onix-creds/socket", "iroh-key:/run/custom-creds/agent.sock"],
        adt_socket_svc.sections.Unit.After == ["network-online.target", "onix-creds-agent.socket"],
        adt_socket_svc.sections.Unit.Wants == ["network-online.target", "onix-creds-agent.socket"],
        !(std.record.has_field "ReadOnlyPaths" adt_socket_svc.sections.Service),
        !(std.record.has_field "artifacts" adt_socket_out),
        credentials.assert_no_dangling_credentials adt_socket_out,
        credentials.assert_zero_clan_vars adt_socket_out,

        # Positive: standalone minimal-TCB `aspen-vault serve` mode (no `vault` subcommand, no `molten` package)
        standalone_svc.sections.Service.ExecStart
        == "%{standalone_bin} serve --listen 127.0.0.1:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault",
        !(std.string.contains "/bin/molten" standalone_svc.sections.Service.ExecStart),
        !(std.string.contains " vault serve" standalone_svc.sections.Service.ExecStart),
        standalone_host.packages == [standalone_store],
        !(std.record.has_field "artifacts" standalone_out),
        credentials.assert_no_dangling_credentials standalone_out,
        credentials.assert_zero_clan_vars standalone_out,
        standalone_iroh_svc.sections.Service.ExecStart
        == "%{standalone_bin} serve --listen 100.100.103.95:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault --iroh-key-file %d/iroh-key --peer-map /etc/aspen-vault/peers.json --iroh-listen 192.168.1.239:9422",
        standalone_iroh_svc.sections.Unit.After == ["network-online.target", "tailscaled.service"],
        standalone_iroh_svc.sections.Unit.Wants == ["network-online.target", "tailscaled.service"],
        standalone_iroh_host.packages == [standalone_store],
        credentials.assert_no_dangling_credentials standalone_iroh_out,
        credentials.assert_zero_clan_vars standalone_iroh_out,

        # Positive: standalone minimal-TCB `aspen-vault serve` with 2-of-3 Shamir `kek_shares` + `uki_policy_file`
        std.is_string (std.serialize 'Json shamir_uki_settings),
        shamir_uki_svc.sections.Service.ExecStart
        == "%{standalone_bin} serve --listen 127.0.0.1:8443 --kek-shares %d/kek-share-1,%d/kek-share-2 --state-dir /var/lib/aspen-vault --uki-policy /etc/aspen-vault/uki-policy.json",
        !(std.string.contains "--kek-file" shamir_uki_svc.sections.Service.ExecStart),
        shamir_uki_svc.sections.Service.LoadCredential
        == ["kek-share-1:/etc/aspen-vault/share-1.json", "kek-share-2:/etc/aspen-vault/share-3.json"],
        shamir_uki_svc.sections.Service.ReadOnlyPaths
        == ["/etc/aspen-vault/share-1.json", "/etc/aspen-vault/share-3.json", "/etc/aspen-vault/uki-policy.json"],
        !(std.record.has_field "artifacts" shamir_uki_out),
        credentials.assert_no_dangling_credentials shamir_uki_out,
        credentials.assert_zero_clan_vars shamir_uki_out,

        # Positive: legacy `molten vault serve` mode preserves `molten` package and subcommand
        local_host.packages == [mock_pkgs.molten],

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_ok (
          _validate_settings_impl
            (
              plain_cfg_no_kek
              & {
                kek_shares = ["/etc/aspen-vault/share-1.json", "/etc/aspen-vault/share-3.json"],
                uki_policy_file = "/etc/aspen-vault/uki-policy.json",
              }
            )
            "aspen2"
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg_no_kek & { kek_shares = [] }) "aspen2")
          "at least 2 share paths",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg_no_kek & { kek_shares = ["/etc/aspen-vault/share-1.json"] }) "aspen2")
          "at least 2 share paths",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { kek_shares = ["/etc/aspen-vault/share-1.json", "/etc/aspen-vault/share-3.json"] }) "aspen2")
          "mutually exclusive",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg_no_kek
                & {
                  kek_source = 'Socket { credential = "kek" },
                  kek_shares = ["/etc/aspen-vault/share-1.json", "/etc/aspen-vault/share-3.json"],
                }
              )
              "aspen2"
          )
          "mutually exclusive",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg_no_kek & { kek_shares = ["/etc/aspen-vault/share-1.json", "/nix/store/aaaa-share-2.json"] }) "aspen2")
          "non-store absolute paths",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg_no_kek & { kek_shares = ["/etc/aspen-vault/share-1.json", "/run/secrets/share-2.json"] }) "aspen2")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg_no_kek & { kek_shares = ["/etc/aspen-vault/share-1.json", "/etc/aspen-vault/../shadow"] }) "aspen2")
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg_no_kek & { kek_shares = ["/etc/aspen-vault/share,1.json", "/etc/aspen-vault/share-2.json"] }) "aspen2")
          "commas or whitespace",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { uki_policy_file = "/nix/store/aaaa-uki-policy.json" }) "aspen2")
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { uki_policy_file = "/run/secrets/uki-policy.json" }) "aspen2")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { uki_policy_file = "/etc/aspen-vault/../uki-policy.json" }) "aspen2")
          "path traversal",
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { aspen_vault_bin = standalone_bin }) "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { aspen_vault_bin = "/usr/bin/aspen-vault" }) "aspen1")
          "invalid aspen_vault_bin",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { aspen_vault_bin = "/nix/store/00000000000000000000000000000000-molten/bin/molten" }) "aspen1")
          "invalid aspen_vault_bin",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { aspen_vault_bin = "/nix/store/short-aspen-vault/bin/aspen-vault" }) "aspen1")
          "invalid aspen_vault_bin",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { aspen_vault_bin = "/nix/store/00000000000000000000000000000000-aspen-vault/../evil/bin/aspen-vault" }) "aspen1")
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { aspen_vault_bin = "%{standalone_bin} --extra" }) "aspen1")
          "invalid aspen_vault_bin",
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { listen_addr | force = "[::1]:8443" }) "aspen1"),
        onix.testing.assert_ok (
          _validate_settings_impl
            (plain_cfg & { iroh_key_source = 'Socket { credential = "iroh-key" }, iroh_listen = "192.168.1.239:9422" })
            "aspen1"
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { kek_source = 'LocalFile { credential = "kek", path = "/nix/store/aaaa-kek.key" } }) "aspen1")
          "/nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { kek_source = 'LocalFile { credential = "kek", path = "/run/secrets/aspen-vault/kek.key" } }) "aspen1")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_source = 'Socket { credential = "iroh-key", socket = "/run/secrets/socket" } }) "aspen1")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { kek_file | force = "/nix/store/aaaa-kek.key" }) "aspen1")
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { kek_file | force = "/run/secrets/vars/aspen-vault/kek.key" }) "aspen1")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { kek_file | force = "/var/lib/aspen-vault/../shadow" }) "aspen1")
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/nix/store/aaaa-iroh.key" }) "aspen1")
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/run/secrets/aspen-vault/iroh.key" }) "aspen1")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peer_map_file = "/etc/aspen-vault/peers.json" }) "aspen1")
          "requires iroh_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_listen = "192.168.1.239:9422" }) "aspen1")
          "requires iroh_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "not-a-socket" }) "aspen1")
          "invalid listen_addr",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "127.0.0.1:70000" }) "aspen1")
          "invalid listen_addr",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "999.0.0.1:8443" }) "aspen1")
          "invalid listen_addr",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "relative/vault" }) "aspen1")
          "non-root, non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "/nix/store/aaaa-vault" }) "aspen1")
          "non-root, non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { state_dir | force = "/var/lib/../etc" }) "aspen1")
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { kek = "deadbeef" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { private_key = "leaked" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_ok (
          _validate_settings_impl
            (plain_cfg & { iroh_enabled = true, iroh_alpn = "/onix/vault/1", iroh_port = 8444, iroh_fleet_registry = "/etc/kiln/iroh-fleet.json" })
            "aspen1"
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_alpn = "bad-alpn" }) "aspen1")
          "invalid iroh_alpn",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_port = 0 }) "aspen1")
          "invalid iroh_port",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_port = 70000 }) "aspen1")
          "invalid iroh_port",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_fleet_registry = "/run/secrets/iroh.json" }) "aspen1")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_fleet_registry = "/nix/store/aaaa-iroh.json" }) "aspen1")
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_fleet_registry = "/etc/kiln/../shadow" }) "aspen1")
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_enabled = true, lan_interface = "tailscale0" }) "aspen1")
          "forbids tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lan_interface = "tailscale0" }) "aspen1")
          "forbids tailscale0",
        onix.testing.assert_ok
          (_validate_settings_impl (plain_cfg & { iroh_enabled = false, lan_interface = "tailscale0" }) "aspen1"),

        # Positive: aspen-vault paired with onix-creds-agent using merged mappings_map
        # produces zero Clan vars/ artifacts and passes assert_zero_clan_vars
        !(std.record.has_field "artifacts" paired_vault_out),
        !(std.record.has_field "artifacts" paired_agent_out),
        !(std.record.has_field "artifacts" paired_combined_out),
        credentials.assert_no_dangling_credentials paired_vault_out,
        credentials.assert_zero_clan_vars paired_vault_out,
        credentials.assert_no_dangling_credentials paired_agent_out,
        credentials.assert_zero_clan_vars paired_agent_out,
        credentials.assert_no_dangling_credentials paired_combined_out,
        credentials.assert_zero_clan_vars paired_combined_out,
        paired_agent_cfg.vault_endpoints == ["http://127.0.0.1:8443"],
        std.array.length paired_agent_cfg.mappings == 2,
        (std.array.at 0 paired_agent_cfg.mappings).unit == "tailscaled-autoconnect.service",
        (std.array.at 1 paired_agent_cfg.mappings).unit == "vaultwarden.service",

        # Positive: backwards-compatible single-node defaults emit fail-closed replication-policy.json (disabled) & no rotate units
        std.is_string (std.serialize 'Json defaults),
        local_repl_policy.schema == "aspen.vault-replication-policy.v1",
        local_repl_policy.enabled == false,
        local_repl_policy.cluster_size == 1,
        local_repl_policy.kek_peer_quorum == null,
        local_repl_policy.peers == [],
        local_repl_policy.lease_rotation.enable == false,
        local_repl_policy.lease_rotation.schedule == "hourly",
        !(std.record.has_field "aspen-vault-rotate.service" local_host.units),
        !(std.record.has_field "aspen-vault-rotate.timer" local_host.units),

        # Positive: 5-node replicated Aspen Vault + live Iroh server + auto peer-map + 3-of-5 Shamir quorum + daemon-API lease rotation
        std.is_string (std.serialize 'Json replicated_5node_settings),
        replicated_5node_svc.sections.Service.ExecStart
        == "%{standalone_bin} serve --listen 127.0.0.1:8443 --kek-file %d/kek --state-dir /var/lib/aspen-vault --iroh-key-file %d/iroh-key --peer-map /etc/aspen-vault/peer-map.json --iroh-listen 192.168.1.239:8444",
        replicated_5node_svc.sections.Service.LoadCredential
        == ["kek:/var/lib/aspen-vault/kek.key", "iroh-key:/var/lib/kiln-fleet/iroh-secret.key"],
        std.array.elem "/etc/aspen-vault/peer-map.json" replicated_5node_svc.sections.Service.ReadOnlyPaths,
        std.array.length (std.record.fields replicated_5node_peer_map.peers) == 5,
        replicated_5node_peer_map.peers."1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94" == "aspen1",
        replicated_5node_peer_map.peers."9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846" == "britton-mac-pro",
        replicated_5node_policy.schema == "aspen.vault-replication-policy.v1",
        replicated_5node_policy.enabled == true,
        replicated_5node_policy.machine == "aspen1",
        replicated_5node_policy.self_endpoint_id == "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
        replicated_5node_policy.iroh_key_file == "/var/lib/kiln-fleet/iroh-secret.key",
        replicated_5node_policy.iroh_listen == "192.168.1.239:8444",
        replicated_5node_policy.peer_map_file == "/etc/aspen-vault/peer-map.json",
        replicated_5node_policy.transport_underlay == "direct-lan-iroh",
        replicated_5node_policy.tailscale_forbidden == true,
        replicated_5node_policy.alpn == "/onix/vault/1",
        replicated_5node_policy.udp_port == 8444,
        replicated_5node_policy.cluster_size == 5,
        replicated_5node_policy.kek_peer_quorum == 3,
        std.array.length replicated_5node_policy.peers == 4,
        (std.array.at 0 replicated_5node_policy.peers).vault_port == 8444,
        (std.array.at 0 replicated_5node_policy.peers).endpoint
        == "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:8444",
        (std.array.at 3 replicated_5node_policy.peers).endpoint
        == "iroh://9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846@192.168.1.52:8444",
        !(std.string.contains "100." replicated_5node_policy_raw),
        replicated_5node_policy.lease_rotation.enable == true,
        replicated_5node_policy.lease_rotation.schedule == "*-*-* *:00:00",
        replicated_rotate_timer.wanted_by == ["timers.target"],
        replicated_rotate_timer.sections.Timer.OnCalendar == "*-*-* *:00:00",
        replicated_rotate_timer.sections.Timer.Unit == "aspen-vault-rotate.service",
        replicated_rotate_svc.sections.Service.Type == "oneshot",
        replicated_rotate_svc.sections.Service.ExecStart
        == "%{standalone_bin} rotate-due --server http://127.0.0.1:8443 --json",
        !(std.record.has_field "LoadCredential" replicated_rotate_svc.sections.Service),
        !(std.record.has_field "ReadWritePaths" replicated_rotate_svc.sections.Service),
        replicated_rotate_svc.sections.Service.NoNewPrivileges == "true",
        replicated_rotate_svc.sections.Service.ProtectSystem == "strict",
        replicated_rotate_svc.sections.Service.MemoryDenyWriteExecute == "true",
        replicated_rotate_svc.sections.Service.InaccessiblePaths == ["/run/secrets"],
        replicated_rotate_svc.sections.Unit.After == ["aspen-vault.service"],
        replicated_rotate_svc.sections.Unit.Requires == ["aspen-vault.service"],
        !(std.record.has_field "artifacts" replicated_5node_out),
        credentials.assert_no_dangling_credentials replicated_5node_out,
        credentials.assert_zero_clan_vars replicated_5node_out,

        # Negative contract tests: 5-node replication, live Iroh enforcement, Shamir peer quorum, and lease rotation schedule
        onix.testing.assert_ok (
          _validate_settings_impl
            (
              plain_cfg
              & {
                iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                iroh_listen = "192.168.1.239:8444",
                self_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
                replication_enable = true,
                replication_peers = five_node_remote_peers,
                kek_peer_quorum = 3,
                lease_rotation_enable = true,
                lease_rotation_schedule = "hourly",
              }
            )
            "aspen1"
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { replication_enable = true, replication_peers = five_node_remote_peers }) "aspen1")
          "requires iroh_key_file or iroh_key_source",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  replication_enable = true,
                  replication_peers = five_node_remote_peers,
                }
              )
              "aspen1"
          )
          "requires iroh_listen",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "100.100.103.95:8444",
                  replication_enable = true,
                  replication_peers = five_node_remote_peers,
                }
              )
              "aspen1"
          )
          "RFC1918 direct LAN IPv4",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:9422",
                  replication_enable = true,
                  replication_peers = five_node_remote_peers,
                }
              )
              "aspen1"
          )
          "must match iroh_port",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  self_endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
                  replication_enable = true,
                  replication_peers = five_node_remote_peers,
                }
              )
              "aspen1"
          )
          "must not duplicate a remote peer endpoint_id",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  replication_enable = true,
                  replication_peers = [
                    {
                      host = "bad-ts",
                      lan_ipv4 = "100.100.103.95",
                      endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
                    },
                  ],
                }
              )
              "aspen1"
          )
          "RFC1918 direct LAN IPv4",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  replication_enable = true,
                  replication_peers = [
                    {
                      host = "bad-zero",
                      lan_ipv4 = "0.0.0.0",
                      endpoint_id = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5",
                    },
                  ],
                }
              )
              "aspen1"
          )
          "RFC1918 direct LAN IPv4",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  replication_enable = true,
                  replication_peers = [
                    {
                      host = "bad-key",
                      lan_ipv4 = "192.168.1.252",
                      endpoint_id = "not-a-hex64-key",
                    },
                  ],
                }
              )
              "aspen1"
          )
          "64-character lowercase hex",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  replication_enable = true,
                  replication_peers = [
                    {
                      host = "aspen1",
                      lan_ipv4 = "192.168.1.239",
                      endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
                    },
                  ],
                }
              )
              "aspen1"
          )
          "must not include self host",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  replication_enable = true,
                  replication_peers = [
                    std.array.at 0 five_node_remote_peers,
                    (std.array.at 1 five_node_remote_peers) & { lan_ipv4 | force = "192.168.1.252" },
                  ],
                }
              )
              "aspen1"
          )
          "lan_ipv4 addresses must be unique",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { replication_enable = true, replication_peers = [] }) "aspen1")
          "at least one peer",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (plain_cfg & { iroh_enabled = false, replication_enable = true, replication_peers = five_node_remote_peers })
              "aspen1"
          )
          "requires iroh_enabled = true",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  replication_enable = true,
                  replication_peers = five_node_remote_peers,
                  kek_peer_quorum = 1,
                }
              )
              "aspen1"
          )
          "must be >= 2",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  replication_enable = true,
                  replication_peers = five_node_remote_peers,
                  kek_peer_quorum = 6,
                }
              )
              "aspen1"
          )
          "exceeds total cluster size",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { replication_peers = [], kek_peer_quorum = 2 }) "aspen1")
          "exceeds total cluster size",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lease_rotation_enable = true, lease_rotation_schedule = "" }) "aspen1")
          "invalid lease_rotation_schedule",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { lease_rotation_enable = true, lease_rotation_schedule = "hourly; rm -rf /" }) "aspen1")
          "invalid lease_rotation_schedule",

        # Positive & negative tests: direct-LAN RFC1918 HTTP listener exact /32 host firewall scoping
        direct_lan_http_host.firewall.allowed_tcp_ports == [],
        direct_lan_http_host.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        direct_lan_http_host.firewall.extra_input_rules
        == ["iifname \"enp191s0\" ip saddr { 192.168.1.130, 192.168.1.132, 192.168.1.239, 192.168.1.252, 192.168.1.52 } tcp dport 8443 counter accept comment \"aspen-vault direct-LAN HTTP\""],
        !(std.string.contains "/24" (std.array.first direct_lan_http_host.firewall.extra_input_rules)),
        !(std.array.elem "tailscaled.service" direct_lan_http_host.units."aspen-vault.service".sections.Unit.After),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "192.168.1.239:8443" }) "aspen1")
          "requires lan_interface",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "192.168.1.239:8443", iroh_enabled = false, lan_interface = "tailscale0" }) "aspen1")
          "forbids tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "192.168.1.239:8443", lan_interface = "enp191s0" }) "aspen1")
          "broad /24 subnets are forbidden",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "192.168.1.239:8443", lan_interface = "enp191s0", http_allowed_sources = ["192.168.1.0/24"] }) "aspen1")
          "exact /32 RFC1918 IPv4",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "192.168.1.239:8443", lan_interface = "enp191s0", http_allowed_sources = ["100.100.103.95"] }) "aspen1")
          "exact /32 RFC1918 IPv4",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "192.168.1.239:8443", lan_interface = "enp191s0", http_allowed_sources = ["0.0.0.0"] }) "aspen1")
          "exact /32 RFC1918 IPv4",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "192.168.1.239:8443", lan_interface = "enp191s0", http_allowed_sources = [] }) "aspen1")
          "non-empty array",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_addr | force = "192.168.1.239:8443", lan_interface = "enp191s0", http_allowed_sources = ["192.168.1.239", "192.168.1.239"] }) "aspen1")
          "duplicate IPv4",

        # Positive & negative tests: per-user extra_peers enrollment & /mantle/store aspen_vault_bin
        replicated_with_user_peer_map.peers."%{user_ep}" == "brittonr-aspen3",
        replicated_with_user_peer_map.peers."1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94" == "aspen1",
        replicated_with_user_peer_map.peers."3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b" == "aspen3",
        standalone_extra_peers_map.peers."%{user_ep}" == "brittonr-aspen3",
        std.string.contains "--peer-map /etc/aspen-vault/peer-map.json" standalone_extra_peers_host.units."aspen-vault.service".sections.Service.ExecStart,
        onix.testing.assert_ok (
          _validate_settings_impl
            (plain_cfg & { aspen_vault_bin = "/mantle/store/00000000000000000000000000000000-aspen-vault-0.1.0/bin/aspen-vault" })
            "aspen3"
        ),
        onix.testing.assert_ok (
          _validate_settings_impl
            (plain_cfg & { aspen_vault_bin = "/mantle/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-aspen-vault-0.1.0/bin/aspen-vault" })
            "aspen3"
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key", extra_peers = { "not-a-hex64-key" = "brittonr-aspen3" } }) "aspen3")
          "64-character lowercase hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key", extra_peers = { "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" = "brittonr-aspen3" } }) "aspen3")
          "64-character lowercase hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key", extra_peers = { "%{user_ep}" = "BrittonR" } }) "aspen3")
          "must match ^[a-z][a-z0-9_-]{0,63}$",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key", extra_peers = { "%{user_ep}" = "../evil" } }) "aspen3")
          "must match ^[a-z][a-z0-9_-]{0,63}$",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { extra_peers = { "%{user_ep}" = "brittonr-aspen3" } }) "aspen3")
          "requires iroh_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key", peer_map_file = "/etc/aspen-vault/custom.json", extra_peers = { "%{user_ep}" = "brittonr-aspen3" } }) "aspen3")
          "mutually exclusive with explicit peer_map_file",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  iroh_listen = "192.168.1.239:8444",
                  replication_enable = true,
                  replication_peers = five_node_remote_peers,
                  extra_peers = { "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b" = "impersonator" },
                }
              )
              "aspen1"
          )
          "collides with replication_peers",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  self_endpoint_id = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94",
                  extra_peers = { "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94" = "brittonr-aspen1" },
                }
              )
              "aspen1"
          )
          "collides with self_endpoint_id",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
                  extra_peers = { "%{user_ep}" = "aspen3" },
                }
              )
              "aspen3"
          )
          "collides with host identity",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
