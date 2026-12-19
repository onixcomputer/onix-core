# Native OnixOS systemd AF_UNIX credential broker daemon (`onix-creds-agent.socket`
# + `onix-creds-agent.service`).
#
# Serves systemd's native `LoadCredential=<name>:/run/onix-creds/socket` protocol
# from Aspen Vault (`molten vault`) with:
# - Hardened AF_UNIX socket (`ListenStream=/run/onix-creds/socket`, `SocketMode=0600`,
#   `SocketUser=root`, `SocketGroup=root`, `Accept=no`)
# - Hardened `onix-creds-agent.service` with `RuntimeDirectory=onix-creds`,
#   `StateDirectory=onix-creds-agent`, `ExecStartPre` config validation, and
#   strict systemd sandboxing (preserving `/proc/<pid>/cgroup` visibility for
#   `ProcfsCgroupResolver` peer identity verification)
# - Declarative `/etc/onix-creds-agent/config.json` rendered from typed Nickel
#   settings (`machine_name`, `vault_endpoints`, `cache_path`, `mappings`,
#   `peer_policy`)
# - Compile-time contracts rejecting path traversal, empty/malformed endpoints,
#   raw `/run/secrets/...` or `/nix/store/...` key paths, invalid unit/credential
#   names, and duplicate `(unit, credential_name)` mappings.
#
# Binary source: `OnixResearch/kiln` crate `onix-creds-agent`.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let valid_unit_suffixes = [
    ".service",
    ".socket",
    ".timer",
    ".mount",
    ".automount",
    ".path",
    ".swap",
    ".scope",
    ".slice",
    ".target",
    ".device",
  ]
  in
  let is_valid_machine_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 128
    && !(std.string.is_match "^[.-]" v)
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9._-]+$" v
  in
  let is_valid_iroh_endpoint = fun ep =>
    if !(std.is_string ep) || !(std.string.is_match "^iroh://[^\\s\\n\\r]+$" ep) then
      false
    else
      let rest = std.string.substring 7 (std.string.length ep) ep in
      let at_parts = std.string.split "@" rest in
      if std.array.length at_parts == 1 then
        fleet.is_lower_hex64 (std.array.at 0 at_parts)
      else if std.array.length at_parts == 2 then
        let eid = std.array.at 0 at_parts in
        let host_port = std.array.at 1 at_parts in
        let hp_parts = std.string.split ":" host_port in
        std.array.length hp_parts == 2
        && fleet.is_lower_hex64 eid
        && fleet.is_direct_lan_ipv4 (std.array.at 0 hp_parts)
        && fleet.extract_port host_port > 0
      else
        false
  in
  let is_forbidden_http_host = fun host =>
    host == "0.0.0.0"
    || std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}$" host
  in
  let is_valid_http_endpoint = fun ep =>
    if !(std.is_string ep) then
      false
    else if std.string.is_match "^https?://[^\\s\\n\\r]+$" ep then
      let scheme_len = if std.string.is_match "^https://" ep then 8 else 7 in
      let rest = std.string.substring scheme_len (std.string.length ep) ep in
      let authority = std.array.first (std.string.split "/" rest) in
      let host =
        if std.string.is_match "^\\[" authority then
          authority
        else
          std.array.first (std.string.split ":" authority)
      in
      std.string.length host > 0 && !(is_forbidden_http_host host)
    else
      false
  in
  let is_valid_endpoint = fun ep =>
    std.is_string ep
    && std.string.length ep > 8
    && (
      is_valid_http_endpoint ep
      || is_valid_iroh_endpoint ep
    )
  in
  let is_valid_unit_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 256
    && !(std.string.is_match "^[.-]" v)
    && !(std.string.contains ".." v)
    && !(std.string.contains "/" v)
    && !(std.string.contains "\\" v)
    && std.string.is_match "^[A-Za-z0-9:_@.-]+$" v
    && (
      valid_unit_suffixes
      |> std.array.any (fun suffix =>
        let slen = std.string.length suffix in
        let vlen = std.string.length v in
        vlen > slen && std.string.substring (vlen - slen) vlen v == suffix
      )
    )
  in
  let is_valid_credential_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 64
    && v != "."
    && v != ".."
    && !(std.string.contains ":" v)
    && !(std.string.contains "/" v)
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9._-]+$" v
  in
  let is_valid_coord_component = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 128
    && v != "."
    && v != ".."
    && !(std.string.contains ".." v)
    && !(std.string.contains "\\" v)
    && !(std.string.is_match "^/" v)
    && !(std.string.is_match "/$" v)
    && !(std.string.contains "//" v)
    && std.string.is_match "^[!-~]+$" v
  in
  let is_valid_peer_policy = fun v =>
    std.is_string v
    && (v == "strict_systemd" || std.string.is_match "^allow_uid:(0|[1-9][0-9]{0,9})$" v)
  in
  let is_valid_socket_path = fun v =>
    credentials.is_valid_non_store_secret_path v
    && std.string.is_match "^/run/[^\\s\\n\\r]+$" v
  in
  let parent_dir = fun path =>
    let parts = std.string.split "/" path in
    let count = std.array.length parts in
    if count <= 2 then
      "/"
    else
      parts
      |> std.array.slice 0 (count - 1)
      |> std.string.join "/"
  in
  let find_duplicate_mapping = fun mappings =>
    (
      mappings
      |> std.array.fold_left
        (fun acc m =>
          if acc.dup != null then
            acc
          else
            let key = "%{m.unit}/%{m.credential_name}" in
            if std.record.has_field key acc.seen then
              { seen = acc.seen, dup = { unit = m.unit, credential_name = m.credential_name } }
            else
              { seen = std.record.insert key true acc.seen, dup = null }
        )
        { seen = {}, dup = null }
    ).dup
  in
  let extract_map_mappings = fun raw_map =>
    raw_map
    |> std.record.fields
    |> std.array.sort std.string.compare
    |> std.array.map (fun k => std.record.get k raw_map)
  in
  let sort_mappings_canonical = fun ms =>
    ms
    |> std.array.sort (fun a b =>
      std.string.compare "%{a.unit}/%{a.credential_name}" "%{b.unit}/%{b.credential_name}"
    )
  in
  let MachineName =
    std.contract.custom (fun label value =>
      if is_valid_machine_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid machine_name '%{std.to_string value}': must be 1..=128 chars [A-Za-z0-9._-]+, not starting with '.' or '-', with no '..'"
        |> std.contract.blame
    )
  in
  let VaultEndpoint =
    std.contract.custom (fun label value =>
      if is_valid_endpoint value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid vault_endpoint '%{std.to_string value}': must use http://, https://, or iroh:// with no whitespace"
        |> std.contract.blame
    )
  in
  let NonEmptyEndpoints =
    std.contract.custom (fun label value =>
      if !(std.is_array value) || std.array.length value == 0 then
        label
        |> std.contract.label.with_message "vault_endpoints must contain at least one endpoint"
        |> std.contract.blame
      else
        let bad = value |> std.array.filter (fun ep => !(is_valid_endpoint ep)) in
        if std.array.length bad > 0 then
          label
          |> std.contract.label.with_message "invalid vault_endpoint '%{std.to_string (std.array.first bad)}': must use http://, https://, or iroh:// with no whitespace"
          |> std.contract.blame
        else
          'Ok value
    )
  in
  let SystemdUnitName =
    std.contract.custom (fun label value =>
      if is_valid_unit_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid systemd unit name '%{std.to_string value}': must end with a valid systemd unit suffix and contain no path traversal"
        |> std.contract.blame
    )
  in
  let CoordComponent =
    std.contract.custom (fun label value =>
      if is_valid_coord_component value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid secret coordinate component '%{std.to_string value}': must be non-empty printable ASCII without '..', '\\', leading/trailing '/', or '//'"
        |> std.contract.blame
    )
  in
  let PeerPolicy =
    std.contract.custom (fun label value =>
      if is_valid_peer_policy value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid peer_policy '%{std.to_string value}': expected 'strict_systemd' or 'allow_uid:<uid>'"
        |> std.contract.blame
    )
  in
  let AgentSocketPath =
    std.contract.custom (fun label value =>
      if is_valid_socket_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid socket_path '%{std.to_string value}': must be a traversal-free absolute path under /run/"
        |> std.contract.blame
    )
  in
  let CredentialMapping = {
    unit
      | doc "Systemd unit name requesting the credential (e.g. vaultwarden.service)."
      | SystemdUnitName,
    credential_name
      | doc "Systemd LoadCredential= identifier (e.g. admin_token)."
      | credentials.CredentialName,
    scope
      | doc "Aspen Vault secret scope (e.g. 'shared' or 'machine:aspen1')."
      | CoordComponent,
    artifact
      | doc "Aspen Vault artifact name (e.g. 'vaultwarden')."
      | CoordComponent,
    file
      | doc "Aspen Vault leaf file name (e.g. 'admin_token')."
      | CoordComponent,
  }
  in
  let UniqueMappings =
    std.contract.custom (fun label value =>
      if !(std.is_array value) then
        label
        |> std.contract.label.with_message "mappings must be an array of CredentialMapping records"
        |> std.contract.blame
      else
        let dup = find_duplicate_mapping value in
        if dup != null then
          label
          |> std.contract.label.with_message "duplicate credential mapping for (%{dup.unit}, %{dup.credential_name})"
          |> std.contract.blame
        else
          'Ok value
    )
  in
  let UniqueMappingMap =
    std.contract.custom (fun label value =>
      if !(std.is_record value) then
        label
        |> std.contract.label.with_message "mappings_map must be a record of CredentialMapping records"
        |> std.contract.blame
      else
        let entries = extract_map_mappings value in
        let dup = find_duplicate_mapping entries in
        if dup != null then
          label
          |> std.contract.label.with_message "duplicate credential mapping in mappings_map for (%{dup.unit}, %{dup.credential_name})"
          |> std.contract.blame
        else
          'Ok value
    )
  in
  let forbidden_inline_secret_fields = [
    "bearer_token",
    "sealing_key",
    "secret",
    "password",
    "token",
    "private_key",
  ]
  in
  let _validate_settings_impl = fun cfg machine_name_fallback =>
    let machine_name =
      if std.record.has_field "machine_name" cfg then cfg.machine_name else machine_name_fallback
    in
    let present_forbidden =
      forbidden_inline_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let bad_endpoints =
      if std.is_array cfg.vault_endpoints then
        cfg.vault_endpoints |> std.array.filter (fun ep => !(is_valid_endpoint ep))
      else
        ["<non-array>"]
    in
    let has_iroh_endpoint =
      std.is_array cfg.vault_endpoints
      && (cfg.vault_endpoints |> std.array.any (fun ep => std.is_string ep && std.string.is_match "^iroh://" ep))
    in
    let has_iroh_key_file = std.record.has_field "iroh_key_file" cfg in
    let has_mappings_map = std.record.has_field "mappings_map" cfg in
    let mappings_map_valid_type = !has_mappings_map || std.is_record cfg.mappings_map in
    let all_mappings =
      (if std.is_array cfg.mappings then cfg.mappings else [])
      @ (if has_mappings_map && std.is_record cfg.mappings_map then extract_map_mappings cfg.mappings_map else [])
    in
    let bad_units =
      all_mappings |> std.array.filter (fun m => !(is_valid_unit_name m.unit))
    in
    let bad_cred_names =
      all_mappings |> std.array.filter (fun m => !(is_valid_credential_name m.credential_name))
    in
    let bad_scopes =
      all_mappings |> std.array.filter (fun m => !(is_valid_coord_component m.scope))
    in
    let bad_artifacts =
      all_mappings |> std.array.filter (fun m => !(is_valid_coord_component m.artifact))
    in
    let bad_files =
      all_mappings |> std.array.filter (fun m => !(is_valid_coord_component m.file))
    in
    let dup = find_duplicate_mapping all_mappings in
    if std.array.length present_forbidden > 0 then
      'Error { message = "onix-creds-agent rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_valid_machine_name machine_name) then
      'Error { message = "onix-creds-agent invalid machine_name '%{machine_name}'" }
    else if !(std.is_array cfg.vault_endpoints) || std.array.length cfg.vault_endpoints == 0 then
      'Error { message = "onix-creds-agent vault_endpoints must contain at least one endpoint" }
    else if std.array.length bad_endpoints > 0 then
      'Error { message = "onix-creds-agent invalid vault_endpoint '%{std.array.first bad_endpoints}' (Tailscale CGNAT 100.64.0.0/10 and 0.0.0.0 are forbidden in http(s):// and iroh:// endpoints; iroh:// requires 64-hex Ed25519 key and RFC1918 direct-LAN IPv4:port)" }
    else if fleet.has_duplicates cfg.vault_endpoints then
      'Error { message = "onix-creds-agent vault_endpoints must not contain duplicate entries" }
    else if !mappings_map_valid_type then
      'Error { message = "onix-creds-agent mappings_map must be a record of CredentialMapping entries" }
    else if credentials.has_path_traversal cfg.cache_path then
      'Error { message = "onix-creds-agent cache_path rejects path traversal '..'" }
    else if !(credentials.is_valid_non_store_secret_path cfg.cache_path) then
      'Error { message = "onix-creds-agent cache_path must be a non-store absolute path without /run/secrets or '..'" }
    else if credentials.has_path_traversal cfg.socket_path then
      'Error { message = "onix-creds-agent socket_path rejects path traversal '..'" }
    else if !(is_valid_socket_path cfg.socket_path) then
      'Error { message = "onix-creds-agent socket_path must be a traversal-free absolute path under /run/" }
    else if credentials.is_forbidden_secret_path cfg.sealing_key_file then
      'Error { message = "onix-creds-agent sealing_key_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if credentials.has_path_traversal cfg.sealing_key_file then
      'Error { message = "onix-creds-agent sealing_key_file rejects path traversal '..'" }
    else if !(credentials.is_valid_non_store_secret_path cfg.sealing_key_file) then
      'Error { message = "onix-creds-agent sealing_key_file must be a non-store absolute path" }
    else if has_iroh_endpoint && !has_iroh_key_file then
      'Error { message = "onix-creds-agent requires iroh_key_file when vault_endpoints contains iroh:// endpoints so VaultIrohServer peer-map authentication succeeds" }
    else if has_iroh_key_file && credentials.is_forbidden_secret_path cfg.iroh_key_file then
      'Error { message = "onix-creds-agent iroh_key_file rejects raw /run/secrets paths" }
    else if has_iroh_key_file && credentials.has_path_traversal cfg.iroh_key_file then
      'Error { message = "onix-creds-agent iroh_key_file rejects path traversal '..'" }
    else if has_iroh_key_file && !(credentials.is_valid_non_store_secret_path cfg.iroh_key_file) then
      'Error { message = "onix-creds-agent iroh_key_file must be a non-store absolute path (rejects /nix/store and /run/secrets)" }
    else if !(is_valid_peer_policy cfg.peer_policy) then
      'Error { message = "onix-creds-agent invalid peer_policy '%{cfg.peer_policy}' (expected 'strict_systemd' or 'allow_uid:<uid>')" }
    else if std.array.length bad_units > 0 then
      'Error { message = "onix-creds-agent mapping has invalid systemd unit name '%{(std.array.first bad_units).unit}'" }
    else if std.array.length bad_cred_names > 0 then
      'Error { message = "onix-creds-agent mapping has invalid credential_name '%{(std.array.first bad_cred_names).credential_name}'" }
    else if std.array.length bad_scopes > 0 then
      'Error { message = "onix-creds-agent mapping has invalid scope coordinate '%{(std.array.first bad_scopes).scope}' (path traversal or malformed segment rejected)" }
    else if std.array.length bad_artifacts > 0 then
      'Error { message = "onix-creds-agent mapping has invalid artifact coordinate '%{(std.array.first bad_artifacts).artifact}' (path traversal or malformed segment rejected)" }
    else if std.array.length bad_files > 0 then
      'Error { message = "onix-creds-agent mapping has invalid file coordinate '%{(std.array.first bad_files).file}' (path traversal or malformed segment rejected)" }
    else if dup != null then
      'Error { message = "onix-creds-agent duplicate credential mapping for (%{dup.unit}, %{dup.credential_name})" }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/onix-creds-agent",
        description = "Native OnixOS systemd AF_UNIX credential broker (onix-creds-agent.socket + onix-creds-agent.service) streaming authorized secrets from Aspen Vault to LoadCredential= units.",
        categories = ["security", "secrets", "credentials", "vault"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Native OnixOS systemd-host credential broker emitting hardened AF_UNIX socket, service unit, and /etc/onix-creds-agent/config.json.",
          },
        ],
      },
      packages = [
        "onix-creds-agent",
      ],
      roles.host = {
        machine_name
          | doc "Logical machine name reported to Aspen Vault (defaults to args.machine_name)."
          | MachineName
          | optional,
        vault_endpoints
          | doc "Ordered Aspen Vault endpoints (http://, https://, or iroh://); must be non-empty."
          | NonEmptyEndpoints
          | default
          = ["http://127.0.0.1:8443"],
        cache_path
          | doc "Absolute non-store path for the AES-256-GCM sealed offline credential cache."
          | credentials.NonStoreSecretPath
          | default
          = "/var/lib/onix-creds-agent/cache.json",
        socket_path
          | doc "AF_UNIX credential socket path under /run/ (default /run/onix-creds/socket)."
          | AgentSocketPath
          | default
          = "/run/onix-creds/socket",
        sealing_key_file
          | doc "Absolute non-store path to the 32-byte (or 64-hex) local cache sealing key (rejects /nix/store and raw /run/secrets/...)."
          | credentials.NonStoreSecretPath
          | default
          = "/run/artifacts/onix-creds-agent/sealing.key",
        iroh_key_file
          | doc "Optional absolute non-store path to the host's Ed25519 Iroh client identity key (required when vault_endpoints contains iroh:// endpoints; loaded via systemd LoadCredential=iroh-key:<path> and exported as ONIX_CREDS_IROH_KEY_FILE=%d/iroh-key)."
          | credentials.NonStoreSecretPath
          | optional,
        peer_policy
          | doc "Peer verification policy ('strict_systemd' for production cgroup + UID 0 enforcement, or 'allow_uid:<uid>')."
          | PeerPolicy
          | default
          = "strict_systemd",
        mappings
          | doc "Fail-closed list of (unit, credential_name) -> (scope, artifact, file) secret mappings; duplicates are rejected."
          | Array CredentialMapping
          | UniqueMappings
          | default
          = [],
        mappings_map
          | doc "Keyed record of (unit, credential_name) -> (scope, artifact, file) secret mappings enabling conflict-free `&` merging across multiple host modules (emitted deterministically sorted by unit/credential_name; duplicates within mappings_map or across mappings and mappings_map are rejected)."
          | { _ : CredentialMapping }
          | UniqueMappingMap
          | default
          = {},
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
      let resolved_machine_name =
        if std.record.has_field "machine_name" cfg then cfg.machine_name else args.machine_name
      in
      let resolved_mappings =
        cfg.mappings
        @ (
          if std.record.has_field "mappings_map" cfg then
            sort_mappings_canonical (extract_map_mappings cfg.mappings_map)
          else
            []
        )
      in
      let has_iroh_key_file = std.record.has_field "iroh_key_file" cfg in
      let config_path = "/etc/onix-creds-agent/config.json" in
      let config_json =
        std.serialize 'Json (
          {
            machine_name = resolved_machine_name,
            vault_endpoints = cfg.vault_endpoints,
            cache_path = cfg.cache_path,
            peer_policy = cfg.peer_policy,
            mappings =
              resolved_mappings
              |> std.array.map (fun m => {
                unit = m.unit,
                credential_name = m.credential_name,
                scope = m.scope,
                artifact = m.artifact,
                file = m.file,
              }),
          }
          & (
            if has_iroh_key_file then
              {
                iroh_key_file = cfg.iroh_key_file,
                iroh_key_credential = "%d/iroh-key",
              }
            else
              {}
          )
        )
        ++ "\n"
      in
      let socket_dir = parent_dir cfg.socket_path in
      let cache_dir = parent_dir cfg.cache_path in
      let rw_paths =
        [socket_dir, "/var/lib/onix-creds-agent"]
        @ (if cache_dir != "/var/lib/onix-creds-agent" && cache_dir != socket_dir then [cache_dir] else [])
      in
      let has_iroh_endpoint =
        cfg.vault_endpoints
        |> std.array.any (fun ep => std.string.is_match "^iroh://" ep)
      in
      let address_families =
        if has_iroh_endpoint || has_iroh_key_file then
          ["AF_UNIX", "AF_INET", "AF_INET6", "AF_NETLINK"]
        else
          ["AF_UNIX", "AF_INET", "AF_INET6"]
      in
      let load_credentials =
        ["sealing-key:%{cfg.sealing_key_file}"]
        @ (if has_iroh_key_file then ["iroh-key:%{cfg.iroh_key_file}"] else [])
      in
      let iroh_env_opt =
        if has_iroh_key_file then
          { Environment = ["ONIX_CREDS_IROH_KEY_FILE=%d/iroh-key"] }
        else
          {}
      in
      let artifact_paths =
        [{ path = cfg.sealing_key_file, secret = true }]
        @ (if has_iroh_key_file then [{ path = cfg.iroh_key_file, secret = true }] else [])
      in
      let exec_start_args = [
        "%{p."onix-creds-agent"}/bin/onix-creds-agent",
        "serve",
        "--config",
        shell_arg config_path,
        "--socket",
        shell_arg cfg.socket_path,
        "--key-file",
        shell_arg cfg.sealing_key_file,
      ]
      in
      {
        output =
          {
            host = {
              packages = [p."onix-creds-agent"],
              files."onix-creds-agent/config.json" = {
                text = config_json,
                mode = "0600",
                user = "root",
                group = "root",
              },
              units = {
                "onix-creds-agent.socket" = {
                  sections = {
                    Unit = {
                      Description = "OnixOS systemd AF_UNIX credential broker socket",
                    },
                    Socket = {
                      ListenStream = cfg.socket_path,
                      SocketMode = "0600",
                      SocketUser = "root",
                      SocketGroup = "root",
                      Accept = "no",
                    },
                  },
                  wanted_by = ["sockets.target"],
                },
                "onix-creds-agent.service" = {
                  sections = {
                    Unit = {
                      Description = "OnixOS systemd credential broker agent (%{resolved_machine_name})",
                      After = ["onix-creds-agent.socket"],
                      Requires = ["onix-creds-agent.socket"],
                      X-Restart-Triggers = std.hash 'Sha256 config_json,
                    },
                    Service =
                      {
                        Type = "simple",
                        ExecStartPre = "%{p."onix-creds-agent"}/bin/onix-creds-agent check-config --config %{shell_arg config_path}",
                        ExecStart = std.string.join " " exec_start_args,
                        LoadCredential = load_credentials,
                        RuntimeDirectory = "onix-creds",
                        RuntimeDirectoryMode = "0700",
                        StateDirectory = "onix-creds-agent",
                        StateDirectoryMode = "0700",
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
                        SystemCallArchitectures = "native",
                        SystemCallFilter = ["@system-service", "~@privileged"],
                        ReadWritePaths = rw_paths,
                        Restart = "always",
                        RestartSec = "2s",
                      }
                      & iroh_env_opt,
                  },
                  wanted_by = ["multi-user.target"],
                },
              },
              firewall = {
                allowed_tcp_ports = [],
                allowed_udp_ports = [],
              },
            },
          }
          & credentials.from_paths onix artifact_paths,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        "onix-creds-agent" = "/nix/store/00000000000000000000000000000000-onix-creds-agent",
      }
      in
      let run_output = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "onix-creds-agent",
              role_name = 'host,
              instance_name = "onix-creds-agent",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let sample_mappings = [
        {
          unit = "vaultwarden.service",
          credential_name = "admin_token",
          scope = "host/aspen1",
          artifact = "vaultwarden-brittonr-vault",
          file = "admin_token",
        },
        {
          unit = "searxng.service",
          credential_name = "kagi_env",
          scope = "shared",
          artifact = "searxng-kagi",
          file = "env-file",
        },
      ]
      in
      let aspen1_out =
        run_output
          "aspen1"
          {
            vault_endpoints | force = [
              "http://127.0.0.1:8443",
              "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:8444",
            ],
            iroh_key_file = "/var/lib/kiln-fleet/iroh-secret.key",
            mappings | force = sample_mappings,
          }
      in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let sock = aspen1.units."onix-creds-agent.socket" in
      let svc = aspen1.units."onix-creds-agent.service" in
      let parsed_cfg = std.deserialize 'Json aspen1.files."onix-creds-agent/config.json".text in
      let custom_out =
        run_output
          "aspen2"
          {
            machine_name = "aspen2-custom",
            socket_path | force = "/run/onix-creds-custom/agent.sock",
            cache_path | force = "/var/cache/onix-creds/offline.json",
            sealing_key_file | force = "/etc/onix-creds-agent/sealing.key",
            peer_policy | force = "allow_uid:1000",
          }
      in
      let custom = custom_out.host | onix.host.HostOutput in
      let plain_cfg = {
        vault_endpoints = ["http://127.0.0.1:8443"],
        cache_path = "/var/lib/onix-creds-agent/cache.json",
        socket_path = "/run/onix-creds/socket",
        sealing_key_file = "/run/artifacts/onix-creds-agent/sealing.key",
        peer_policy = "strict_systemd",
        mappings = sample_mappings,
      }
      in
      let duplicate_mappings = [
        {
          unit = "vaultwarden.service",
          credential_name = "admin_token",
          scope = "host/aspen1",
          artifact = "vaultwarden",
          file = "admin_token",
        },
        {
          unit = "vaultwarden.service",
          credential_name = "admin_token",
          scope = "shared",
          artifact = "vaultwarden",
          file = "admin_token",
        },
      ]
      in
      let mod_vaultwarden = {
        sealing_key_file | force = "/var/lib/onix-creds-agent/sealing.key",
        mappings_map = {
          "z_vaultwarden_admin" = {
            unit = "vaultwarden.service",
            credential_name = "admin_token",
            scope = "machine:aspen2",
            artifact = "vaultwarden",
            file = "admin_token",
          },
        },
      }
      in
      let mod_searxng = {
        mappings_map = {
          "a_searxng_kagi" = {
            unit = "searxng.service",
            credential_name = "kagi_env",
            scope = "shared",
            artifact = "searxng-kagi",
            file = "env-file",
          },
          "m_grafana_admin" = {
            unit = "grafana.service",
            credential_name = "admin_password",
            scope = "machine:aspen2",
            artifact = "grafana",
            file = "admin_password",
          },
        },
      }
      in
      let merged_ab_out = run_output "aspen2" (mod_vaultwarden & mod_searxng) in
      let merged_ba_out = run_output "aspen2" (mod_searxng & mod_vaultwarden) in
      let merged_ab = merged_ab_out.host | onix.host.HostOutput in
      let merged_ba = merged_ba_out.host | onix.host.HostOutput in
      let merged_cfg = std.deserialize 'Json merged_ab.files."onix-creds-agent/config.json".text in
      let hybrid_out =
        run_output
          "aspen2"
          {
            sealing_key_file | force = "/var/lib/onix-creds-agent/sealing.key",
            mappings | force = [
              {
                unit = "sshd.service",
                credential_name = "ssh-host-ed25519-key",
                scope = "machine:aspen2",
                artifact = "openssh",
                file = "ssh.id_ed25519",
              },
            ],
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
      let hybrid_cfg = std.deserialize 'Json (hybrid_out.host | onix.host.HostOutput).files."onix-creds-agent/config.json".text in
      [
        # Positive: hardened socket unit
        sock.wanted_by == ["sockets.target"],
        sock.sections.Socket.ListenStream == "/run/onix-creds/socket",
        sock.sections.Socket.SocketMode == "0600",
        sock.sections.Socket.SocketUser == "root",
        sock.sections.Socket.SocketGroup == "root",
        sock.sections.Socket.Accept == "no",

        # Positive: hardened service unit + exact CLI flags (immediate socket activation, no network-online stall)
        svc.wanted_by == ["multi-user.target"],
        svc.sections.Unit.Requires == ["onix-creds-agent.socket"],
        svc.sections.Unit.After == ["onix-creds-agent.socket"],
        !(std.record.has_field "Wants" svc.sections.Unit),
        svc.sections.Service.ExecStartPre
        == "/nix/store/00000000000000000000000000000000-onix-creds-agent/bin/onix-creds-agent check-config --config /etc/onix-creds-agent/config.json",
        svc.sections.Service.ExecStart
        == "/nix/store/00000000000000000000000000000000-onix-creds-agent/bin/onix-creds-agent serve --config /etc/onix-creds-agent/config.json --socket /run/onix-creds/socket --key-file /run/artifacts/onix-creds-agent/sealing.key",
        svc.sections.Service.LoadCredential
        == ["sealing-key:/run/artifacts/onix-creds-agent/sealing.key", "iroh-key:/var/lib/kiln-fleet/iroh-secret.key"],
        svc.sections.Service.Environment == ["ONIX_CREDS_IROH_KEY_FILE=%d/iroh-key"],
        parsed_cfg.iroh_key_file == "/var/lib/kiln-fleet/iroh-secret.key",
        parsed_cfg.iroh_key_credential == "%d/iroh-key",
        svc.sections.Service.RuntimeDirectory == "onix-creds",
        svc.sections.Service.StateDirectory == "onix-creds-agent",
        svc.sections.Service.ProtectSystem == "strict",
        svc.sections.Service.NoNewPrivileges == "true",
        svc.sections.Service.MemoryDenyWriteExecute == "true",
        svc.sections.Service.PrivateDevices == "true",
        svc.sections.Service.ProtectHome == "true",
        svc.sections.Service.UMask == "0077",
        svc.sections.Service.ReadWritePaths == ["/run/onix-creds", "/var/lib/onix-creds-agent"],

        # Positive: declarative /etc/onix-creds-agent/config.json matches AgentConfig
        aspen1.files."onix-creds-agent/config.json".mode == "0600",
        parsed_cfg.machine_name == "aspen1",
        std.array.length parsed_cfg.vault_endpoints == 2,
        std.array.first parsed_cfg.vault_endpoints == "http://127.0.0.1:8443",
        parsed_cfg.cache_path == "/var/lib/onix-creds-agent/cache.json",
        parsed_cfg.peer_policy == "strict_systemd",
        std.array.length parsed_cfg.mappings == 2,
        (std.array.first parsed_cfg.mappings).unit == "vaultwarden.service",
        (std.array.first parsed_cfg.mappings).scope == "host/aspen1",

        # Positive: artifact wiring + dangling credential audit + zero open firewall ports
        aspen1_out.artifacts."onix-creds-agent".files."sealing.key".secret,
        credentials.assert_no_dangling_credentials aspen1_out,
        credentials.assert_no_dangling_credentials custom_out,
        credentials.assert_zero_clan_vars custom_out,
        aspen1.firewall.allowed_tcp_ports == [],
        aspen1.firewall.allowed_udp_ports == [],

        # Positive: custom paths & peer_policy override
        custom.units."onix-creds-agent.socket".sections.Socket.ListenStream == "/run/onix-creds-custom/agent.sock",
        (std.deserialize 'Json custom.files."onix-creds-agent/config.json".text).machine_name == "aspen2-custom",
        (std.deserialize 'Json custom.files."onix-creds-agent/config.json".text).peer_policy == "allow_uid:1000",
        std.array.elem "/var/cache/onix-creds" custom.units."onix-creds-agent.service".sections.Service.ReadWritePaths,
        !(std.record.has_field "artifacts" custom_out),

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = [] }) "aspen1")
          "at least one endpoint",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["ftp://invalid"] }) "aspen1")
          "invalid vault_endpoint",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["http://100.100.103.95:8443", "http://127.0.0.1:8443"] }) "aspen1")
          "invalid vault_endpoint",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["https://100.64.0.1:8443"] }) "aspen1")
          "invalid vault_endpoint",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["http://0.0.0.0:8443"] }) "aspen1")
          "invalid vault_endpoint",
        onix.testing.assert_ok
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["http://[::1]:8443"] }) "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["http://127.0.0.1:8443", "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@100.100.103.95:8444"] }) "aspen1")
          "invalid vault_endpoint",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["http://127.0.0.1:8443", "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@0.0.0.0:8444"] }) "aspen1")
          "invalid vault_endpoint",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["http://127.0.0.1:8443", "iroh://not-a-hex-key@192.168.1.252:8444"] }) "aspen1")
          "invalid vault_endpoint",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["http://127.0.0.1:8443", "http://127.0.0.1:8443"] }) "aspen1")
          "duplicate entries",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vault_endpoints | force = ["http://127.0.0.1:8443", "iroh://1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5@192.168.1.252:8444"] }) "aspen1")
          "requires iroh_key_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/run/secrets/iroh.key" }) "aspen1")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/nix/store/aaaa-iroh.key" }) "aspen1")
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { iroh_key_file = "/var/lib/../etc/shadow" }) "aspen1")
          "path traversal",
        std.array.elem "AF_NETLINK" svc.sections.Service.RestrictAddressFamilies,
        !(std.array.elem "AF_NETLINK" custom.units."onix-creds-agent.service".sections.Service.RestrictAddressFamilies),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cache_path | force = "/var/lib/../etc/shadow" }) "aspen1")
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cache_path | force = "/nix/store/aaaa-cache.json" }) "aspen1")
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { socket_path | force = "/run/onix-creds/../escape" }) "aspen1")
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { socket_path | force = "/tmp/onix-creds.sock" }) "aspen1")
          "under /run/",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { sealing_key_file | force = "/run/secrets/vars/onix-creds/sealing.key" }) "aspen1")
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { sealing_key_file | force = "/nix/store/aaaa-sealing.key" }) "aspen1")
          "non-store absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { sealing_key_file | force = "/etc/onix-creds/../shadow" }) "aspen1")
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { peer_policy | force = "allow_all" }) "aspen1")
          "invalid peer_policy",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { machine_name = "../evil" }) "aspen1")
          "invalid machine_name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mappings | force = duplicate_mappings }) "aspen1")
          "duplicate credential mapping",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mappings | force = [{ unit = "not-a-unit", credential_name = "tok", scope = "shared", artifact = "a", file = "f" }] }) "aspen1")
          "invalid systemd unit name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mappings | force = [{ unit = "app.service", credential_name = "bad:name", scope = "shared", artifact = "a", file = "f" }] }) "aspen1")
          "invalid credential_name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mappings | force = [{ unit = "app.service", credential_name = "tok", scope = "../escape", artifact = "a", file = "f" }] }) "aspen1")
          "invalid scope coordinate",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mappings | force = [{ unit = "app.service", credential_name = "tok", scope = "shared", artifact = "../escape", file = "f" }] }) "aspen1")
          "invalid artifact coordinate",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mappings | force = [{ unit = "app.service", credential_name = "tok", scope = "shared", artifact = "a", file = "/abs" }] }) "aspen1")
          "invalid file coordinate",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bearer_token = "leaked-inline-token" }) "aspen1")
          "inline secret fields",

        # Positive: keyed mappings_map merges across 2 host modules via `&` without array conflicts
        # and emits deterministic canonically sorted JSON independent of merge order
        merged_ab.files."onix-creds-agent/config.json".text == merged_ba.files."onix-creds-agent/config.json".text,
        std.array.length merged_cfg.mappings == 3,
        (std.array.at 0 merged_cfg.mappings).unit == "grafana.service",
        (std.array.at 0 merged_cfg.mappings).credential_name == "admin_password",
        (std.array.at 1 merged_cfg.mappings).unit == "searxng.service",
        (std.array.at 1 merged_cfg.mappings).credential_name == "kagi_env",
        (std.array.at 2 merged_cfg.mappings).unit == "vaultwarden.service",
        (std.array.at 2 merged_cfg.mappings).credential_name == "admin_token",
        !(std.record.has_field "artifacts" merged_ab_out),
        credentials.assert_no_dangling_credentials merged_ab_out,
        credentials.assert_zero_clan_vars merged_ab_out,

        # Positive: legacy mappings array and keyed mappings_map combine cleanly
        std.array.length hybrid_cfg.mappings == 2,
        (std.array.at 0 hybrid_cfg.mappings).unit == "sshd.service",
        (std.array.at 1 hybrid_cfg.mappings).unit == "tailscaled-autoconnect.service",
        credentials.assert_zero_clan_vars hybrid_out,

        # Negative: mappings_map contract & cross-duplicate checks
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  mappings | force = [],
                  mappings_map = {
                    k1 = { unit = "vaultwarden.service", credential_name = "admin_token", scope = "machine:aspen1", artifact = "vaultwarden", file = "admin_token" },
                    k2 = { unit = "vaultwarden.service", credential_name = "admin_token", scope = "shared", artifact = "vaultwarden", file = "admin_token" },
                  },
                }
              )
              "aspen1"
          )
          "duplicate credential mapping",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  mappings_map = {
                    dup_with_array = { unit = "vaultwarden.service", credential_name = "admin_token", scope = "shared", artifact = "vaultwarden", file = "admin_token" },
                  },
                }
              )
              "aspen1"
          )
          "duplicate credential mapping",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  mappings_map = {
                    bad_unit = { unit = "not-a-unit", credential_name = "tok", scope = "shared", artifact = "a", file = "f" },
                  },
                }
              )
              "aspen1"
          )
          "invalid systemd unit name",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl
              (
                plain_cfg
                & {
                  mappings_map = {
                    bad_scope = { unit = "app.service", credential_name = "tok", scope = "../escape", artifact = "a", file = "f" },
                  },
                }
              )
              "aspen1"
          )
          "invalid scope coordinate",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mappings_map = [] }) "aspen1")
          "mappings_map must be a record",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
