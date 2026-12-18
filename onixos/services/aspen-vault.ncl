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
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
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
    && !(std.string.is_match "^/nix/store(/|$)" v)
  in
  let is_under_dir = fun dir path =>
    path == dir || std.string.is_match "^%{dir}/" path
  in
  let is_valid_aspen_vault_bin = fun v =>
    std.is_string v
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(credentials.has_path_traversal v)
    && std.string.is_match "^/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+/bin/aspen-vault$" v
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
        |> std.contract.label.with_message "invalid aspen_vault_bin '%{std.to_string value}': expected /nix/store/<32-char-hash>-<name>/bin/aspen-vault"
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
    std.is_string v && std.string.is_match "^/onix/[a-z0-9-]+/[0-9]+$" v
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
  let _validate_settings_impl = fun cfg _machine_name =>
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
    let iroh_transport_enabled = if has_iroh_enabled then cfg.iroh_enabled else false in
    let has_iroh_alpn = std.record.has_field "iroh_alpn" cfg in
    let has_iroh_port = std.record.has_field "iroh_port" cfg in
    let has_iroh_fleet_registry = std.record.has_field "iroh_fleet_registry" cfg in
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
        message = "aspen-vault invalid aspen_vault_bin '%{std.to_string cfg.aspen_vault_bin}': expected /nix/store/<32-char-hash>-<name>/bin/aspen-vault",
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
    else if (iroh_transport_enabled || (std.record.has_field "open_iroh_firewall" cfg && cfg.open_iroh_firewall)) && std.record.has_field "lan_interface" cfg && cfg.lan_interface == "tailscale0" then
      'Error { message = "aspen-vault forbids tailscale0 as lan_interface when Iroh firewall is enabled" }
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
          | doc "Enable EndpointId-ready Iroh QUIC transport configuration (/etc/aspen-vault/iroh-transport.json) and LAN UDP firewall rule for iroh_port. Default false preserves zero behavioral change on existing hosts."
          | Bool
          | default
          = false,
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
        open_iroh_firewall
          | doc "Open the configured iroh_listen UDP port in the host firewall (never opens HTTP listen_addr)."
          | Bool
          | default
          = false,
        lan_interface
          | doc "Optional physical LAN interface name (e.g. enp191s0) scoping Iroh UDP firewall rules."
          | onix.NonEmptyString
          | optional,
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
        @ (if has_peer_map then ["--peer-map", shell_arg cfg.peer_map_file] else [])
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
        @ (if has_peer_map && !(is_under_dir cfg.state_dir cfg.peer_map_file) then [cfg.peer_map_file] else [])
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
      let iroh_files_out =
        if iroh_transport_enabled then
          {
            files = {
              "aspen-vault/iroh-transport.json".text =
                std.serialize 'Json {
                  schema = "onix.aspen-vault.iroh-transport.v1",
                  enabled = true,
                  machine = args.machine_name,
                  alpn = cfg.iroh_alpn,
                  udp_port = cfg.iroh_port,
                  endpoint_id_allowlist_path = cfg.iroh_fleet_registry,
                  iroh_fleet_registry = cfg.iroh_fleet_registry,
                  peer_map_file = if has_peer_map then cfg.peer_map_file else null,
                  iroh_listen = if has_iroh_listen then cfg.iroh_listen else null,
                }
                ++ "\n",
            },
          }
        else
          {}
      in
      let listen_udp_ports =
        if cfg.open_iroh_firewall && has_iroh_listen then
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
      let firewall_out =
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
      in
      {
        output =
          {
            host =
              {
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
                units."aspen-vault.service" = {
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
                firewall = firewall_out,
              }
              & iroh_files_out,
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
      let standalone_store = "/nix/store/00000000000000000000000000000000-aspen-vault-0.1.0-263b775cc" in
      let standalone_bin = "%{standalone_store}/bin/aspen-vault" in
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
            open_iroh_firewall | force = true,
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
        open_iroh_firewall = false,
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
        local_host.firewall.allowed_udp_ports == [],
        !(std.record.has_field "files" local_out.host),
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
        iroh_host.firewall.interfaces.enp191s0.allowed_udp_ports == [9422],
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
          (_validate_settings_impl (plain_cfg & { open_iroh_firewall | force = true, lan_interface = "tailscale0" }) "aspen1")
          "forbids tailscale0",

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
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
