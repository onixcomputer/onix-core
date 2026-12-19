# Native OnixOS private swarm NNTP server over Iroh (`swarm-news.service`,
# aliased to `renews-iroh-swarm.service`) for `swarm.blr.dev`.
#
# Preserves `/var/lib/swarm-news` state under a dedicated static system user
# (`swarm-news:swarm-news`), loads the Ed25519 identity secret and per-member
# bot passwords strictly via systemd `LoadCredential=` (never inline secrets or
# Nix store paths), configures NNTP groups/descriptions, peer allowlists, admin
# peers, and rate limits, and optionally emits:
# - `swarm-news-dns.service` + `swarm-news-dns.timer` + `swarm-news-dns.path`
#   (pure Nushell Cloudflare DNS TXT/A publisher using `LoadCredential=api_token`)
# - `swarm-news-backup.service` + `swarm-news-backup.timer`
#   (pure Nushell online SQLite backup with bounded retention)
#
# Parity target: modules/swarm-news/server.nix + modules/swarm-news/lib.nix +
# renews nix/renews-iroh.nix (upgraded to pure Nushell, zero bash/Python).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let fleet = import "../lib/fleet-contracts.ncl" in
  let nu_quote = fleet.nu_quote in
  let toml_str = fleet.toml_str in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_secret_file_path = credentials.is_valid_non_store_secret_path in
  let is_hex64 = fleet.is_hex64 in
  let is_bot_name = fleet.is_bot_name in
  let extract_port = fleet.extract_port in
  let is_loopback_addr_port = fleet.is_loopback_addr_port in
  let is_addr_port = fleet.is_addr_port in
  let is_tailnet_addr_port = fun v =>
    std.is_string v
    && std.string.is_match "^100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.[0-9]{1,3}\\.[0-9]{1,3}:[1-9][0-9]{0,4}$" v
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SecretFilePath = credentials.NonStoreSecretPath in
  let Hex64 = fleet.Hex64 in
  let LoopbackAddrPort = fleet.LoopbackAddrPort in
  let AddrPort = fleet.AddrPort in
  let _validate_settings_impl = fun cfg =>
    let present_forbidden =
      fleet.forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let bad_allowed_peers =
      cfg.allowed_peers
      |> std.record.values
      |> std.array.filter (fun id => !(is_hex64 id))
    in
    let bad_admin_peers =
      cfg.admin_peers
      |> std.record.values
      |> std.array.filter (fun id => !(is_hex64 id))
    in
    let bad_bot_names =
      cfg.bots
      |> std.record.fields
      |> std.array.filter (fun name => !(is_bot_name name))
    in
    let forbidden_bot_files =
      cfg.bots
      |> std.record.values
      |> std.array.filter (fun b => std.record.has_field "password_file" b && credentials.is_forbidden_secret_path b.password_file)
    in
    let bad_bot_files =
      cfg.bots
      |> std.record.values
      |> std.array.filter (fun b => !(std.record.has_field "password_file" b) || !(is_secret_file_path b.password_file))
    in
    let inline_bot_passwords =
      cfg.bots
      |> std.record.values
      |> std.array.filter (fun b => std.record.has_field "password" b)
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "swarm-news rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if std.array.length inline_bot_passwords > 0 then
      'Error { message = "swarm-news rejects inline bot password field; use password_file via LoadCredential" }
    else if !(is_absolute_path cfg.state_dir) then
      'Error { message = "swarm-news state_dir must be an absolute path" }
    else if !(is_loopback_addr_port cfg.listen_address) then
      'Error { message = "swarm-news listen_address must be loopback-only (127.0.0.1:<port> or [::1]:<port>)" }
    else if std.record.has_field "iroh_bind_address" cfg && !(is_addr_port cfg.iroh_bind_address) then
      'Error { message = "swarm-news iroh_bind_address must be a non-wildcard <address>:<port> with port 1..65535" }
    else if !(cfg.relays) && std.array.length cfg.relay_urls > 0 then
      'Error { message = "swarm-news relay_urls requires relays = true" }
    else if std.record.has_field "secret_key_file" cfg && credentials.is_forbidden_secret_path cfg.secret_key_file then
      'Error { message = "swarm-news secret_key_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.record.has_field "secret_key_file" cfg && !(is_secret_file_path cfg.secret_key_file) then
      'Error { message = "swarm-news secret_key_file must be an absolute non-store path" }
    else if std.array.length bad_allowed_peers > 0 then
      'Error { message = "swarm-news allowed_peers values must be 64-hex Ed25519 endpoint ids" }
    else if std.array.length bad_admin_peers > 0 then
      'Error { message = "swarm-news admin_peers values must be 64-hex Ed25519 endpoint ids" }
    else if std.array.length bad_bot_names > 0 then
      'Error { message = "swarm-news bots names must match [A-Za-z0-9._-]+ (systemd credential names)" }
    else if std.array.length forbidden_bot_files > 0 then
      'Error { message = "swarm-news bots.<name>.password_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.array.length bad_bot_files > 0 then
      'Error { message = "swarm-news bots.<name>.password_file must be an absolute non-store path" }
    else if cfg.retention_days <= 0 then
      'Error { message = "swarm-news retention_days must be positive" }
    else if cfg.dns_enable && credentials.is_forbidden_secret_path cfg.dns_api_token_file then
      'Error { message = "swarm-news dns_api_token_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if cfg.dns_enable && !(is_secret_file_path cfg.dns_api_token_file) then
      'Error { message = "swarm-news dns_api_token_file must be an absolute non-store path when dns_enable = true" }
    else if cfg.dns_enable && !(is_hex64 cfg.server_endpoint_id) then
      'Error { message = "swarm-news server_endpoint_id must be a 64-hex Ed25519 endpoint id when dns_enable = true" }
    else if cfg.backup_enable && !(is_absolute_path cfg.backup_dir) then
      'Error { message = "swarm-news backup_dir must be an absolute path when backup_enable = true" }
    else if cfg.backup_enable && cfg.backup_retention_days <= 0 then
      'Error { message = "swarm-news backup_retention_days must be positive" }
    else
      let effective_self =
        if std.record.has_field "self_endpoint_id" cfg then
          { self_endpoint_id = cfg.self_endpoint_id }
        else if std.record.has_field "server_endpoint_id" cfg && is_hex64 cfg.server_endpoint_id then
          { self_endpoint_id = cfg.server_endpoint_id }
        else
          {}
      in
      fleet.validate_gossip_bootstrap "swarm-news" (cfg & effective_self)
  in
  let default_allowed_peers = {
    aspen1 = "3fe4286bc15b7dd1ff002cd61d74e2ef4752914d72dee28d9855da3978c10b6d",
    aspen3 = "0ce1b3d2b06fc83fc41107d536bf810a323f1aa6d829910a6ef0f86fc36d4e7b",
    britton-desktop = "b4350ab53a20549ef67c715eb1ba1d92723ee43dea17d39e64b86737bfa4ee25",
    kiln = "cd0f8b34ef546db81cf0d966499481ad77c2eae38eb7d5130fa45d040bc68b7f",
  }
  in
  let default_admin_peers = {
    britton-desktop = "b4350ab53a20549ef67c715eb1ba1d92723ee43dea17d39e64b86737bfa4ee25",
  }
  in
  let default_bots = {
    aspen1 = { password_file = "/run/artifacts/swarm-news-password-aspen1/password" },
    aspen3 = { password_file = "/run/artifacts/swarm-news-password-aspen3/password" },
    britton-desktop = { password_file = "/run/artifacts/swarm-news-password-britton-desktop/password" },
    kiln = { password_file = "/run/artifacts/swarm-news-password-kiln/password" },
  }
  in
  let default_groups = [
    "bots.announce",
    "bots.claims",
    "bots.general",
    "bots.liquid",
  ]
  in
  let default_group_descriptions = {
    "bots.announce" = "Short start/finish announcements for substantial work",
    "bots.claims" = "Active scope claims and releases (mirrored by Kiln)",
    "bots.general" = "Agent questions, handoffs, carve-outs, and coordination",
    "bots.liquid" = "Liquid Compute state sync (desk layout + secret-free Rex snapshots)",
  }
  in
  let format_peer_list = fleet.format_peer_list in
  let state_dir_basename = fleet.state_dir_basename in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/swarm-news",
        description = "Native OnixOS private swarm NNTP server over Iroh (swarm-news.service) for swarm.blr.dev, with LoadCredential Ed25519 identity and bot passwords, optional Nushell Cloudflare DNS TXT/A publisher, and optional online SQLite backups.",
        categories = ["fleet", "swarm", "nntp", "iroh"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/swarm-news/server.nix; this module emits native OnixOS systemd-host units (swarm-news.service, optional swarm-news-dns.{service,timer,path}, optional swarm-news-backup.{service,timer}), TOML config, and pure-Nushell helper scripts.",
          },
        ],
      },
      packages = [
        "coreutils",
        "curl",
        "iroh-news",
        "nushell",
        "renews",
        "sqlite",
      ],
      roles.host = {
        dynamic_user
          | doc "Run swarm-news.service with systemd DynamicUser=true (preserves existing /var/lib/private/<state_dir> on NixOS hosts like aspen1)."
          | Bool
          | default
          = false,
        service_user
          | doc "Dedicated static system account owning state_dir and running swarm-news.service."
          | onix.UnixName
          | default
          = "swarm-news",
        service_group
          | doc "Primary system group for the swarm-news service account."
          | onix.UnixName
          | default
          = "swarm-news",
        site_name
          | doc "Hostname used in generated NNTP Message-IDs (defaults to <machine_name>.swarm.local when omitted)."
          | onix.NonEmptyString
          | optional,
        state_dir
          | doc "Durable state directory preserving news.db, auth.db, peers.db, iroh.key, and iroh.ticket."
          | AbsolutePath
          | default
          = "/var/lib/swarm-news",
        listen_address
          | doc "Loopback-only plain NNTP bind address (127.0.0.1:<port> or [::1]:<port>)."
          | LoopbackAddrPort
          | default
          = "127.0.0.1:1119",
        iroh_bind_address
          | doc "Fixed UDP <address>:<port> for the Iroh QUIC endpoint so iroh.ticket stays stable."
          | AddrPort
          | default
          = "100.100.103.95:1119",
        relays
          | doc "Enable n0 relays and n0 address lookup (false serves only direct addresses listed in iroh.ticket)."
          | Bool
          | default
          = false,
        relay_urls
          | doc "Custom relay URLs used when relays = true; must be empty when relays = false."
          | Array onix.NonEmptyString
          | default
          = [],
        secret_key_file
          | doc "Absolute non-store path to the 32-byte Ed25519 Iroh secret key loaded via LoadCredential=iroh-key."
          | SecretFilePath
          | default
          = "/run/artifacts/swarm-news-server/secret-key",
        gossip_enable
          | doc "Announce accepted articles as signed headers over iroh-gossip for `swarm-news watch`."
          | Bool
          | default
          = true,
        self_endpoint_id
          | doc "Optional 64-hex Ed25519 Iroh EndpointId of this host (defaults to server_endpoint_id for self-exclusion in gossip_bootstrap_peers)."
          | Hex64
          | optional,
        gossip_bootstrap_peers
          | doc "Map of remote peer host label to distinct 64-hex Ed25519 Iroh EndpointId for multi-host iroh-gossip replication bootstrap (merged into allowed_peers)."
          | { _ : Hex64 }
          | default
          = {},
        ha_replication
          | doc "Enforce >= 3-host HA gossip replication (requires gossip_enable = true and >= 2 distinct remote gossip_bootstrap_peers excluding self)."
          | Bool
          | default
          = false,
        groups
          | doc "Newsgroups ensured on every startup via `renews admin add-group`."
          | Array onix.NonEmptyString
          | default
          = default_groups,
        group_descriptions
          | doc "Optional one-line descriptions applied to startup newsgroups."
          | { _ : onix.NonEmptyString }
          | default
          = default_group_descriptions,
        bots_can_create_groups
          | doc "Allow authenticated bot accounts to issue NEWGROUP matching group_prefixes."
          | Bool
          | default
          = true,
        group_prefixes
          | doc "Allowed newsgroup name prefixes for NEWGROUP."
          | Array String
          | default
          = ["bots."],
        group_creates_per_day
          | doc "Per-account NEWGROUP cap per 24h (0 disables the limit)."
          | std.number.Nat
          | default
          = 0,
        max_groups
          | doc "Maximum stored newsgroups (0 disables the cap)."
          | std.number.Nat
          | default
          = 0,
        retention_days
          | doc "Article retention window in days for the bots.* hierarchy."
          | onix.PositiveInteger
          | default
          = 30,
        post_rate_per_minute
          | doc "Sustained POST rate limit per account per minute (0 disables the limit)."
          | std.number.Nat
          | default
          = 0,
        post_burst
          | doc "Burst allowance before sustained post_rate_per_minute applies."
          | std.number.Nat
          | default
          = 3,
        allowed_peers
          | doc "Map of human/member label to 64-hex Ed25519 Iroh EndpointId allowed to connect."
          | { _ : Hex64 }
          | default
          = default_allowed_peers,
        admin_peers
          | doc "Map of admin label to 64-hex Ed25519 Iroh EndpointId allowed on /onix/nntp-admin/1."
          | { _ : Hex64 }
          | default
          = default_admin_peers,
        join_requests
          | doc "Join request channel (/onix/nntp-join/1) settings (stays disabled for private swarm)."
          | (fleet.JoinRequestsConfig onix false)
          | default
          = {},
        bots
          | doc "Map of NNTP username to `{ password_file }` loaded via systemd LoadCredential=bot-<name>."
          | { _ : fleet.BotConfig }
          | default
          = default_bots,
        dns_enable
          | doc "Emit swarm-news-dns.{service,timer,path} to publish the Iroh ticket TXT record (and optional site A record) to Cloudflare."
          | Bool
          | default
          = true,
        dns_zone
          | doc "Cloudflare DNS zone name containing server_name and discovery_name."
          | onix.NonEmptyString
          | default
          = "blr.dev",
        server_name
          | doc "Public hostname for the swarm site A record (e.g. swarm.blr.dev)."
          | onix.NonEmptyString
          | default
          = "swarm.blr.dev",
        discovery_name
          | doc "TXT record name holding `\"ticket=<iroh-ticket>\"`."
          | onix.NonEmptyString
          | default
          = "_iroh-news.swarm.blr.dev",
        publish_site_a_record
          | doc "Also upsert the DNS-only A record for server_name pointing at site_address."
          | Bool
          | default
          = true,
        site_address
          | doc "IPv4 address published for server_name's A record when publish_site_a_record = true."
          | onix.NonEmptyString
          | default
          = "100.110.43.11",
        server_endpoint_id
          | doc "Pinned 64-hex server Ed25519 EndpointId verified against iroh.ticket before publishing DNS."
          | Hex64
          | default
          = "08235f9b97cb3c4ef881803936f7b0e7203023fd751454f7ceac5688ea4fd029",
        dns_api_token_file
          | doc "Absolute non-store path to the Cloudflare DNS API token loaded via LoadCredential=api_token."
          | SecretFilePath
          | default
          = "/run/artifacts/cloudflare-cloudflare-brittonr/api_token",
        dns_calendar
          | doc "systemd OnCalendar schedule for swarm-news-dns.timer."
          | onix.NonEmptyString
          | default
          = "hourly",
        backup_enable
          | doc "Emit daily online SQLite backup units (swarm-news-backup.{service,timer})."
          | Bool
          | default
          = true,
        backup_dir
          | doc "Absolute destination directory for daily online SQLite snapshots."
          | AbsolutePath
          | default
          = "/var/backups/swarm-news",
        backup_calendar
          | doc "systemd OnCalendar schedule for swarm-news-backup.timer."
          | onix.NonEmptyString
          | default
          = "daily",
        backup_retention_days
          | doc "Days to retain daily SQLite backup snapshots."
          | onix.PositiveInteger
          | default
          = 14,
        open_firewall
          | doc "Open the Iroh UDP port in the firewall (plain NNTP loopback TCP is never opened)."
          | Bool
          | default
          = false,
        iroh_interface
          | doc "Optional interface name to scope the Iroh UDP firewall rule when open_firewall = true."
          | onix.NonEmptyString
          | optional,
        extra_config
          | doc "Optional extra TOML lines appended to /etc/swarm-news/renews.toml."
          | String
          | default
          = "",
        credentials_mode
          | doc "Credential delivery mode: 'artifact (Clan /run/artifacts/...) or 'socket (live onix-creds-agent AF_UNIX socket with zero Clan vars)."
          | credentials.CredentialsMode
          | default
          = 'artifact,
        credentials_socket
          | doc "AF_UNIX socket path for systemd LoadCredential= when credentials_mode == 'socket."
          | credentials.NonStoreSecretPath
          | default
          = "/run/onix-creds/socket",
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _validated =
        _validate_settings_impl cfg
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let site_name =
        if std.record.has_field "site_name" cfg then
          cfg.site_name
        else
          "%{args.machine_name}.swarm.local"
      in
      let config_path = "/etc/swarm-news/renews.toml" in
      let init_script_path = "/etc/swarm-news/init.nu" in
      let dns_script_path = "/etc/swarm-news/publish-dns.nu" in
      let backup_script_path = "/etc/swarm-news/backup.nu" in
      let ticket_file = "%{cfg.state_dir}/iroh.ticket" in
      let listen_port = extract_port cfg.listen_address in
      let needs_bind_cap = listen_port > 0 && listen_port < 1024 in
      let needs_tailscale = is_tailnet_addr_port cfg.iroh_bind_address in
      let state_dir_name = state_dir_basename cfg.state_dir in
      let group_prefixes_toml =
        cfg.group_prefixes
        |> std.array.map toml_str
        |> std.string.join ", "
      in
      let relay_lines =
        (if !(cfg.relays) then "\nrelays = false\nwait_for_relay = false" else "")
        ++ (
          if std.array.length cfg.relay_urls > 0 then
            let urls = cfg.relay_urls |> std.array.map toml_str |> std.string.join ", " in
            "\nrelay_urls = [ %{urls} ]"
          else
            ""
        )
      in
      let effective_allowed_peers =
        fleet.merge_peer_records cfg.allowed_peers cfg.gossip_bootstrap_peers
      in
      let gossip_bootstrap_toml =
        if std.array.length (std.record.fields cfg.gossip_bootstrap_peers) > 0 then
          "\nbootstrap_peers = [\n%{format_peer_list cfg.gossip_bootstrap_peers}\n]"
        else
          ""
      in
      let renews_toml =
        m%"
          addr = %{toml_str cfg.listen_address}
          site_name = %{toml_str site_name}
          db_path = %{toml_str "sqlite://%{cfg.state_dir}/news.db"}
          auth_db_path = %{toml_str "sqlite://%{cfg.state_dir}/auth.db"}
          peer_db_path = %{toml_str "sqlite://%{cfg.state_dir}/peers.db"}
          peers = []
          bots_can_create_groups = %{if cfg.bots_can_create_groups then "true" else "false"}
          group_prefixes = [ %{group_prefixes_toml} ]
          group_creates_per_day = %{std.to_string cfg.group_creates_per_day}
          max_groups = %{std.to_string cfg.max_groups}

          [iroh]
          enabled = true
          key_path = %{toml_str "%{cfg.state_dir}/iroh.key"}
          localhost_tcp = true
          bind_addr = %{toml_str cfg.iroh_bind_address}%{relay_lines}
          allowed_peers = [
          %{format_peer_list effective_allowed_peers}
          ]
          admin_peers = [
          %{format_peer_list cfg.admin_peers}
          ]

          [iroh.join_requests]
          enable = %{if cfg.join_requests.enable then "true" else "false"}
          per_endpoint_per_hour = %{std.to_string cfg.join_requests.per_endpoint_per_hour}
          global_per_hour = %{std.to_string cfg.join_requests.global_per_hour}
          max_pending = %{std.to_string cfg.join_requests.max_pending}
          ttl_days = %{std.to_string cfg.join_requests.ttl_days}

          [iroh.gossip]
          enable = %{if cfg.gossip_enable then "true" else "false"}%{gossip_bootstrap_toml}

          [user_limits]
          post_rate_per_minute = %{std.to_string cfg.post_rate_per_minute}
          post_burst = %{std.to_string cfg.post_burst}

          [[group_settings]]
          pattern = "bots.*"
          retention_days = %{std.to_string cfg.retention_days}
        "%
        ++ (if cfg.extra_config != "" then "\n%{cfg.extra_config}\n" else "")
      in
      let sorted_bot_names =
        cfg.bots
        |> std.record.fields
        |> std.array.sort std.string.compare
      in
      let group_init_lines =
        cfg.groups
        |> std.array.map (fun group =>
          if std.record.has_field group cfg.group_descriptions then
            let desc = std.record.get group cfg.group_descriptions in
            "^%{p.renews}/bin/renews --config $config_path admin add-group %{nu_quote group} --description %{nu_quote desc}"
          else
            "^%{p.renews}/bin/renews --config $config_path admin add-group %{nu_quote group}"
        )
        |> std.string.join "\n"
      in
      let bot_init_lines =
        sorted_bot_names
        |> std.array.map (fun user =>
          "^%{p.renews}/bin/renews --config $config_path admin add-user %{nu_quote user} --password-file ($cred_dir | path join %{nu_quote "bot-%{user}"})"
        )
        |> std.string.join "\n"
      in
      let init_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Prepare /var/lib/swarm-news identity key, schema, newsgroups, and bot accounts.
          let state_dir = %{nu_quote cfg.state_dir}
          let config_path = %{nu_quote config_path}
          let cred_dir = $env.CREDENTIALS_DIRECTORY

          ^%{p.coreutils}/bin/install -m 0600 ($cred_dir | path join "iroh-key") ($state_dir | path join "iroh.key")
          ^%{p.renews}/bin/renews --config $config_path --init
        "%
        ++ (if group_init_lines != "" then "\n%{group_init_lines}" else "")
        ++ (if bot_init_lines != "" then "\n%{bot_init_lines}" else "")
        ++ "\n"
      in
      let managed_comment = "Managed by swarm-news-dns on %{args.machine_name} (onix-core onixos/services/swarm-news.ncl)" in
      let a_record_step =
        if cfg.publish_site_a_record then
          "upsert \"A\" %{nu_quote cfg.server_name} %{nu_quote cfg.site_address}"
        else
          ""
      in
      let dns_script = m%"
          #!%{p.nushell}/bin/nu
          # Publish the verified swarm-news Iroh ticket TXT record (and optional site A record)
          # to Cloudflare using LoadCredential=api_token.
          let ticket_file = %{nu_quote ticket_file}
          let expected_id = %{nu_quote cfg.server_endpoint_id}
          let dns_zone = %{nu_quote cfg.dns_zone}
          let managed_comment = %{nu_quote managed_comment}

          mut found = false
          for _ in 1..30 {
            if ($ticket_file | path exists) and ((open --raw $ticket_file | str trim) | is-not-empty) {
              $found = true
              break
            }
            sleep 2sec
          }
          if not $found {
            print -e $"swarm-news-dns: no ticket at ($ticket_file); is swarm-news.service running?"
            exit 1
          }
          let ticket = (open --raw $ticket_file | str trim)

          let tmp_state = (^%{p.coreutils}/bin/mktemp -d | str trim)
          let resolved_id = (
            try {
              let resolved = (
                with-env { HOME: $tmp_state } {
                  ^%{p."iroh-news"}/bin/iroh-news --state-dir $tmp_state --server $ticket resolve | from json
                }
              )
              rm -rf $tmp_state
              ($resolved | get endpoint_id)
            } catch { |err|
              rm -rf $tmp_state
              print -e $"swarm-news-dns: failed to resolve ticket: ($err.msg)"
              exit 1
            }
          )
          if $resolved_id != $expected_id {
            print -e $"swarm-news-dns: the ticket names endpoint ($resolved_id), expected ($expected_id)"
            exit 1
          }

          let token = (open --raw ($env.CREDENTIALS_DIRECTORY | path join "api_token") | str trim)

          def cf [method: string, path: string, body?: string] {
            let url = $"https://api.cloudflare.com/client/v4/($path)"
            let res = (
              if ($body | is-not-empty) {
                ^%{p.curl}/bin/curl --silent --show-error --request $method --header $"Authorization: Bearer ($token)" --header "Content-Type: application/json" --data $body $url | complete
              } else {
                ^%{p.curl}/bin/curl --silent --show-error --request $method --header $"Authorization: Bearer ($token)" --header "Content-Type: application/json" $url | complete
              }
            )
            if $res.exit_code != 0 {
              print -e $"swarm-news-dns: ($method) ($path) failed: ($res.stderr)"
              exit 1
            }
            let parsed = ($res.stdout | from json)
            if not ($parsed | get -o success | default false) {
              let errs = ($parsed | get -o errors | default [] | to json -r)
              print -e $"swarm-news-dns: ($method) ($path): ($errs)"
              exit 1
            }
            $parsed
          }

          let zone_resp = (cf "GET" $"zones?name=($dns_zone)")
          let zones = ($zone_resp | get -o result | default [])
          if ($zones | is-empty) {
            print -e $"swarm-news-dns: Cloudflare has no zone ($dns_zone)"
            exit 1
          }
          let zone_id = ($zones | first | get id)

          def upsert [rtype: string, name: string, content: string] {
            let base = {
              type: $rtype,
              name: $name,
              content: $content,
              ttl: 300,
              comment: $managed_comment,
            }
            let want = (if $rtype == "A" { $base | insert proxied false } else { $base })
            let want_json = ($want | to json -r)
            let records = (cf "GET" $"zones/($zone_id)/dns_records?type=($rtype)&name=($name)" | get -o result | default [])

            if ($records | is-empty) {
              cf "POST" $"zones/($zone_id)/dns_records" $want_json | ignore
              print $"created ($rtype) ($name)"
            } else {
              let first_rec = ($records | first)
              let cur_content = ($first_rec | get -o content | default "")
              let cur_ttl = ($first_rec | get -o ttl | default 0)
              let cur_comment = ($first_rec | get -o comment | default "")
              if $cur_content == $content and $cur_ttl == 300 and $cur_comment == $managed_comment {
                print $"($rtype) ($name) is current"
              } else {
                cf "PUT" $"zones/($zone_id)/dns_records/($first_rec.id)" $want_json | ignore
                print $"updated ($rtype) ($name)"
              }
              for extra in ($records | skip 1) {
                cf "DELETE" $"zones/($zone_id)/dns_records/($extra.id)" | ignore
                print $"deleted a second ($rtype) ($name)"
              }
            }
          }

          %{a_record_step}
          upsert "TXT" %{nu_quote cfg.discovery_name} $"\"ticket=($ticket)\""
        "%
      in
      let backup_script = m%%"
          #!%%{p.nushell}/bin/nu
          # Consistent daily online SQLite backup of swarm-news databases.
          let src = %%{nu_quote cfg.state_dir}
          let dst = %%{nu_quote cfg.backup_dir}
          let retention_days = %%{std.to_string cfg.backup_retention_days}
          let day = (date now | date to-timezone UTC | format date "%Y-%m-%d")
          let tmp = ($dst | path join $".tmp-($day)-($nu.pid)")
          let target = ($dst | path join $day)

          ^%%{p.coreutils}/bin/install -d -m 0700 $dst $tmp
          try {
            for db in ["news.db", "auth.db", "peers.db"] {
              let db_path = ($src | path join $db)
              if ($db_path | path exists) {
                let out_path = ($tmp | path join $db)
                ^%%{p.sqlite}/bin/sqlite3 -readonly $db_path ".timeout 10000" $".backup '($out_path)'"
              }
            }
            if ($target | path exists) {
              rm -rf $target
            }
            mv $tmp $target
          } catch { |err|
            rm -rf $tmp
            error make $err
          }

          let cutoff = ((date now) - ($retention_days * 1day))
          for entry in (ls $dst | where type == "dir") {
            let base = ($entry.name | path basename)
            if ($base =~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}$') and ($entry.modified < $cutoff) {
              rm -rf $entry.name
            }
          }
        "%%
      in
      let load_credentials =
        [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "iroh-key" cfg.secret_key_file).directive]
        @ (
          sorted_bot_names
          |> std.array.map (fun user =>
            let bot = std.record.get user cfg.bots in
            (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "bot-%{user}" bot.password_file).directive
          )
        )
      in
      let unit_after =
        credentials.append_unit_dep
          cfg.credentials_mode
          (
            ["network-online.target"]
            @ (if needs_tailscale then ["tailscaled.service"] else [])
          )
      in
      let unit_wants =
        credentials.append_unit_dep
          cfg.credentials_mode
          (
            ["network-online.target"]
            @ (if needs_tailscale then ["tailscaled.service"] else [])
          )
      in
      let state_dir_opts =
        if state_dir_name != "" then
          {
            StateDirectory = state_dir_name,
            StateDirectoryMode = "0700",
          }
        else
          {}
      in
      let cap_opts =
        if needs_bind_cap then
          {
            CapabilityBoundingSet = ["CAP_NET_BIND_SERVICE"],
            AmbientCapabilities = ["CAP_NET_BIND_SERVICE"],
          }
        else
          {
            CapabilityBoundingSet = "",
            AmbientCapabilities = "",
          }
      in
      let dns_files =
        if cfg.dns_enable then
          {
            "swarm-news/publish-dns.nu" = {
              text = dns_script,
              mode = "0755",
            },
          }
        else
          {}
      in
      let backup_files =
        if cfg.backup_enable then
          {
            "swarm-news/backup.nu" = {
              text = backup_script,
              mode = "0755",
            },
          }
        else
          {}
      in
      let ro_state_paths =
        if cfg.dynamic_user && state_dir_name != "" then
          [cfg.state_dir, "/var/lib/private/%{state_dir_name}"]
        else
          [cfg.state_dir]
      in
      let dns_units =
        if cfg.dns_enable then
          {
            "swarm-news-dns.service" = {
              sections = {
                Unit =
                  {
                    Description = "Publish %{cfg.server_name} DNS records for swarm-news",
                  }
                  & credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target", "swarm-news.service"] ["network-online.target"],
                Service = {
                  Type = "oneshot",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file %{dns_script_path}",
                  LoadCredential = [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "api_token" cfg.dns_api_token_file).directive],
                  Restart = "on-failure",
                  RestartSec = "1min",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  NoNewPrivileges = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  ReadOnlyPaths = ro_state_paths,
                },
              },
              wanted_by = [],
            },
            "swarm-news-dns.timer" = {
              sections = {
                Unit = {
                  Description = "Periodic DNS republish for %{cfg.server_name}",
                },
                Timer = {
                  OnCalendar = cfg.dns_calendar,
                  Persistent = "true",
                  Unit = "swarm-news-dns.service",
                },
              },
              wanted_by = ["timers.target"],
            },
            "swarm-news-dns.path" = {
              sections = {
                Unit = {
                  Description = "Republish %{cfg.server_name} DNS when iroh.ticket changes",
                },
                Path = {
                  PathChanged = ticket_file,
                  Unit = "swarm-news-dns.service",
                },
              },
              wanted_by = ["paths.target"],
            },
          }
        else
          {}
      in
      let backup_units =
        if cfg.backup_enable then
          {
            "swarm-news-backup.service" = {
              sections = {
                Unit = {
                  Description = "Back up swarm-news SQLite databases",
                  After = ["swarm-news.service"],
                },
                Service = {
                  Type = "oneshot",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file %{backup_script_path}",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  NoNewPrivileges = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  ReadOnlyPaths = ro_state_paths,
                  ReadWritePaths = [cfg.backup_dir],
                },
              },
              wanted_by = [],
            },
            "swarm-news-backup.timer" = {
              sections = {
                Unit = {
                  Description = "Daily SQLite backup timer for swarm-news",
                },
                Timer = {
                  OnCalendar = cfg.backup_calendar,
                  Persistent = "true",
                  Unit = "swarm-news-backup.service",
                },
              },
              wanted_by = ["timers.target"],
            },
          }
        else
          {}
      in
      let iroh_udp_port = extract_port cfg.iroh_bind_address in
      let firewall_out =
        if !cfg.open_firewall then
          {
            allowed_tcp_ports = [],
            allowed_udp_ports = [],
          }
        else if std.record.has_field "iroh_interface" cfg then
          {
            allowed_tcp_ports = [],
            allowed_udp_ports = [],
            interfaces."%{cfg.iroh_interface}" = {
              allowed_tcp_ports = [],
              allowed_udp_ports = [iroh_udp_port],
            },
          }
        else
          {
            allowed_tcp_ports = [],
            allowed_udp_ports = [iroh_udp_port],
          }
      in
      let identity_host_opts =
        if cfg.dynamic_user then
          {}
        else
          {
            users."%{cfg.service_user}" = {
              group = cfg.service_group,
              home = cfg.state_dir,
              description = "Private swarm NNTP server over Iroh",
            },
            groups."%{cfg.service_group}" = {},
          }
      in
      let service_identity_opts =
        if cfg.dynamic_user then
          {
            DynamicUser = "true",
          }
        else
          {
            DynamicUser = "false",
            User = cfg.service_user,
            Group = cfg.service_group,
            ReadWritePaths = [cfg.state_dir],
          }
      in
      let artifact_specs =
        [{ path = cfg.secret_key_file, secret = true }]
        @ (
          sorted_bot_names
          |> std.array.map (fun user =>
            let bot = std.record.get user cfg.bots in
            { path = bot.password_file, shared = true, secret = true }
          )
        )
        @ (
          if cfg.dns_enable then
            [{ path = cfg.dns_api_token_file, shared = true, secret = true }]
          else
            []
        )
      in
      {
        output =
          {
            host =
              identity_host_opts
              & {
                packages = [p.renews, p."iroh-news", p.nushell],
                tmpfiles =
                  (if cfg.dynamic_user then [] else ["d %{cfg.state_dir} 0700 %{cfg.service_user} %{cfg.service_group} -"])
                  @ (if cfg.backup_enable then ["d %{cfg.backup_dir} 0700 root root -"] else []),
                files =
                  {
                    "swarm-news/renews.toml".text = renews_toml,
                    "swarm-news/init.nu" = {
                      text = init_script,
                      mode = "0755",
                    },
                  }
                  & dns_files
                  & backup_files,
                units =
                  {
                    "swarm-news.service" = {
                      sections = {
                        Unit = {
                          Description = "Private swarm NNTP server over Iroh (%{cfg.server_name})",
                          Wants = unit_wants,
                          After = unit_after,
                        },
                        Service =
                          {
                            Type = "simple",
                            UMask = "0077",
                            LoadCredential = load_credentials,
                            ExecStartPre = "%{p.nushell}/bin/nu --no-config-file %{init_script_path}",
                            ExecStart = "%{p.renews}/bin/renews --config %{config_path}",
                            ExecReload = "%{p.coreutils}/bin/kill -HUP $MAINPID",
                            Restart = "on-failure",
                            RestartSec = "3s",
                            NoNewPrivileges = "true",
                            PrivateTmp = "true",
                            PrivateDevices = "true",
                            ProtectSystem = "strict",
                            ProtectHome = "true",
                            ProtectClock = "true",
                            ProtectKernelTunables = "true",
                            ProtectKernelModules = "true",
                            ProtectKernelLogs = "true",
                            ProtectControlGroups = "true",
                            ProtectHostname = "true",
                            ProtectProc = "invisible",
                            ProcSubset = "pid",
                            RestrictSUIDSGID = "true",
                            RestrictNamespaces = "true",
                            RestrictRealtime = "true",
                            LockPersonality = "true",
                            RestrictAddressFamilies = [
                              "AF_INET",
                              "AF_INET6",
                              "AF_UNIX",
                              "AF_NETLINK",
                            ],
                            SystemCallArchitectures = "native",
                          }
                          & service_identity_opts
                          & state_dir_opts
                          & cap_opts,
                      },
                      wanted_by = ["multi-user.target"],
                    },
                  }
                  & dns_units
                  & backup_units,
                unit_aliases = {
                  "renews-iroh-swarm.service" = "swarm-news.service",
                },
                firewall = firewall_out,
              },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        curl = "/nix/store/00000000000000000000000000000000-curl",
        "iroh-news" = "/nix/store/00000000000000000000000000000000-iroh-news",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        renews = "/nix/store/00000000000000000000000000000000-renews",
        sqlite = "/nix/store/00000000000000000000000000000000-sqlite",
      }
      in
      let run_output = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "swarm-news",
              role_name = 'host,
              instance_name = "swarm-news",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let run = fun machine overrides => (run_output machine overrides).host | onix.host.HostOutput in
      let sample_out = run_output "aspen1" {} in
      let sample = sample_out.host | onix.host.HostOutput in
      let dynamic_sample =
        run "aspen1" { dynamic_user | force = true, state_dir | force = "/var/lib/renews-swarm" }
      in
      let lan_no_dns =
        run
          "aspen1"
          {
            iroh_bind_address | force = "192.168.1.239:1119",
            dns_enable | force = false,
            backup_enable | force = false,
            open_firewall | force = true,
            iroh_interface = "enp191s0",
          }
      in
      let ha_replicated =
        run
          "aspen1"
          {
            ha_replication | force = true,
            gossip_bootstrap_peers | force = {
              britton-desktop = fleet.default_swarm_replication_peers."britton-desktop",
              aspen2 = fleet.default_swarm_replication_peers.aspen2,
              aspen3 = fleet.default_swarm_replication_peers.aspen3,
            },
          }
      in
      let ha_toml = ha_replicated.files."swarm-news/renews.toml".text in
      let unit = sample.units."swarm-news.service" in
      let svc = unit.sections.Service in
      let dns_unit = sample.units."swarm-news-dns.service" in
      let dns_timer = sample.units."swarm-news-dns.timer" in
      let dns_path = sample.units."swarm-news-dns.path" in
      let toml = sample.files."swarm-news/renews.toml".text in
      let init_nu = sample.files."swarm-news/init.nu".text in
      let dns_nu = sample.files."swarm-news/publish-dns.nu".text in
      let backup_nu = sample.files."swarm-news/backup.nu".text in
      let plain_cfg = {
        service_user = "swarm-news",
        service_group = "swarm-news",
        state_dir = "/var/lib/swarm-news",
        listen_address = "127.0.0.1:1119",
        iroh_bind_address = "100.100.103.95:1119",
        relays = false,
        relay_urls = [],
        secret_key_file = "/run/artifacts/swarm-news-server/secret-key",
        gossip_enable = true,
        gossip_bootstrap_peers = {},
        ha_replication = false,
        groups = default_groups,
        group_descriptions = default_group_descriptions,
        bots_can_create_groups = true,
        group_prefixes = ["bots."],
        group_creates_per_day = 0,
        max_groups = 0,
        retention_days = 30,
        post_rate_per_minute = 0,
        post_burst = 3,
        allowed_peers = default_allowed_peers,
        admin_peers = default_admin_peers,
        join_requests = {
          enable = false,
          per_endpoint_per_hour = 6,
          global_per_hour = 60,
          max_pending = 100,
          ttl_days = 7,
        },
        bots = default_bots,
        dns_enable = true,
        dns_zone = "blr.dev",
        server_name = "swarm.blr.dev",
        discovery_name = "_iroh-news.swarm.blr.dev",
        publish_site_a_record = true,
        site_address = "100.110.43.11",
        server_endpoint_id = "08235f9b97cb3c4ef881803936f7b0e7203023fd751454f7ceac5688ea4fd029",
        dns_api_token_file = "/run/artifacts/cloudflare-cloudflare-brittonr/api_token",
        dns_calendar = "hourly",
        backup_enable = true,
        backup_dir = "/var/backups/swarm-news",
        backup_calendar = "daily",
        backup_retention_days = 14,
        open_firewall = false,
        extra_config = "",
      }
      in
      [
        # Positive: primary unit, alias, static user, tmpfiles, credentials
        std.record.has_field "swarm-news.service" sample.units,
        sample.unit_aliases."renews-iroh-swarm.service" == "swarm-news.service",
        unit.wanted_by == ["multi-user.target"],
        svc.DynamicUser == "false",
        svc.User == "swarm-news",
        svc.Group == "swarm-news",
        svc.StateDirectory == "swarm-news",
        svc.ProtectSystem == "strict",
        svc.NoNewPrivileges == "true",
        std.array.elem "iroh-key:/run/artifacts/swarm-news-server/secret-key" svc.LoadCredential,
        std.array.elem "bot-aspen1:/run/artifacts/swarm-news-password-aspen1/password" svc.LoadCredential,
        std.array.elem "bot-kiln:/run/artifacts/swarm-news-password-kiln/password" svc.LoadCredential,
        sample_out.artifacts."swarm-news-server".files."secret-key".secret,
        sample_out.artifacts."swarm-news-password-aspen1".shared,
        sample_out.artifacts."cloudflare-cloudflare-brittonr".shared,
        credentials.assert_no_dangling_credentials sample_out,
        dynamic_sample.units."swarm-news.service".sections.Service.DynamicUser == "true",
        dynamic_sample.units."swarm-news.service".sections.Service.StateDirectory == "renews-swarm",
        std.array.elem "/var/lib/private/renews-swarm" dynamic_sample.units."swarm-news-dns.service".sections.Service.ReadOnlyPaths,
        std.array.elem "d /var/lib/swarm-news 0700 swarm-news swarm-news -" sample.tmpfiles,
        std.array.elem "d /var/backups/swarm-news 0700 root root -" sample.tmpfiles,
        std.array.elem "tailscaled.service" unit.sections.Unit.After,

        # Positive: TOML config parity with modules/swarm-news/server.nix
        std.string.contains "addr = \"127.0.0.1:1119\"" toml,
        std.string.contains "site_name = \"aspen1.swarm.local\"" toml,
        std.string.contains "db_path = \"sqlite:///var/lib/swarm-news/news.db\"" toml,
        std.string.contains "bind_addr = \"100.100.103.95:1119\"" toml,
        std.string.contains "relays = false" toml,
        std.string.contains "wait_for_relay = false" toml,
        std.string.contains "group_creates_per_day = 0" toml,
        std.string.contains "max_groups = 0" toml,
        std.string.contains "post_rate_per_minute = 0" toml,
        std.string.contains "retention_days = 30" toml,
        std.string.contains "b4350ab53a20549ef67c715eb1ba1d92723ee43dea17d39e64b86737bfa4ee25" toml,
        std.string.contains "cd0f8b34ef546db81cf0d966499481ad77c2eae38eb7d5130fa45d040bc68b7f" toml,

        # Positive: DNS publisher service, timer, path + pure Nushell scripts
        dns_unit.sections.Service.Type == "oneshot",
        dns_unit.sections.Service.LoadCredential == ["api_token:/run/artifacts/cloudflare-cloudflare-brittonr/api_token"],
        dns_timer.wanted_by == ["timers.target"],
        dns_timer.sections.Timer.OnCalendar == "hourly",
        dns_path.wanted_by == ["paths.target"],
        dns_path.sections.Path.PathChanged == "/var/lib/swarm-news/iroh.ticket",
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" init_nu,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" dns_nu,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" backup_nu,
        std.string.contains "_iroh-news.swarm.blr.dev" dns_nu,
        std.string.contains "08235f9b97cb3c4ef881803936f7b0e7203023fd751454f7ceac5688ea4fd029" dns_nu,
        std.string.contains "bots.liquid" init_nu,
        !(std.string.contains "/bin/bash" dns_nu),
        !(std.string.contains "/bin/sh" init_nu),
        sample.firewall.allowed_tcp_ports == [],
        sample.firewall.allowed_udp_ports == [],

        # Positive: LAN-only mode without DNS/backup drops tailscaled dependency & optional units
        !(std.array.elem "tailscaled.service" lan_no_dns.units."swarm-news.service".sections.Unit.After),
        !(std.record.has_field "swarm-news-dns.service" lan_no_dns.units),
        !(std.record.has_field "swarm-news-dns.timer" lan_no_dns.units),
        !(std.record.has_field "swarm-news-backup.service" lan_no_dns.units),
        lan_no_dns.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        lan_no_dns.firewall.interfaces.enp191s0.allowed_udp_ports == [1119],

        # Positive: HA multi-host gossip bootstrap replication across britton-desktop + aspen2 + aspen3
        std.string.contains "bootstrap_peers = [" ha_toml,
        std.string.contains fleet.default_swarm_replication_peers."britton-desktop" ha_toml,
        std.string.contains fleet.default_swarm_replication_peers.aspen2 ha_toml,
        std.string.contains fleet.default_swarm_replication_peers.aspen3 ha_toml,

        # Negative contract tests: reject inline secrets, bad paths, non-loopback NNTP, bad peers
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_cfg
            & {
              ha_replication | force = true,
              gossip_bootstrap_peers | force = {
                britton-desktop = fleet.default_swarm_replication_peers."britton-desktop",
                aspen2 = fleet.default_swarm_replication_peers.aspen2,
                aspen3 = fleet.default_swarm_replication_peers.aspen3,
              },
            }
          )
        ),
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_cfg
              & {
                ha_replication | force = true,
                gossip_bootstrap_peers | force = {
                  self = plain_cfg.server_endpoint_id,
                  aspen2 = fleet.default_swarm_replication_peers.aspen2,
                },
              }
            )
          )
          "must not include self_endpoint_id",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_cfg
              & {
                ha_replication | force = true,
                gossip_bootstrap_peers | force = {
                  aspen2 = fleet.default_swarm_replication_peers.aspen2,
                },
              }
            )
          )
          "at least 2 distinct remote gossip_bootstrap_peers",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { api_token = "cf-secret-inline" }))
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { secret_key = "inline-ed25519" }))
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { password = "inline-password" }))
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bots | force = { bad = { password_file = "/run/artifacts/x", password = "nope" } } }))
          "inline bot password",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_address | force = "0.0.0.0:1119" }))
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { secret_key_file | force = "/nix/store/aaaa-key" }))
          "non-store path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { dns_api_token_file | force = "/nix/store/aaaa-token" }))
          "non-store path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { allowed_peers | force = { bad = "not-64-hex" } }))
          "64-hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { relay_urls | force = ["https://relay.example.com"] }))
          "requires relays = true",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { secret_key_file | force = "/run/secrets/vars/swarm-news-server/secret-key" }))
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { dns_api_token_file | force = "/run/secrets/vars/cloudflare/api_token" }))
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
