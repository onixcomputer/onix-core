# Native OnixOS Renews NNTP server over Iroh (`renews-iroh.service`, slime).
#
# Runs as the dedicated static `renews:renews` user (`DynamicUser = "false"`)
# so existing `/var/lib/renews` state ownership is preserved across rebuilds,
# binds plain NNTP strictly on loopback (`127.0.0.1:119`, with
# `CAP_NET_BIND_SERVICE` when the port is privileged), loads bot passwords
# (`britton-grok`, `ada-grok`) and optional Ed25519 identity key via systemd
# `LoadCredential=`, configures `allowed_peers`, `admin_peers`, `join_requests`,
# `groups`, `group_prefixes`, and rate limits, and opens zero firewall ports
# (Iroh-only transport).
#
# Parity target: machines/aspen1/configuration.nix (`services.renews-iroh` +
# static `renews:renews` override) + renews upstream `nix/renews-iroh.nix`
# (upgraded to pure Nushell init script, zero bash/Python).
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
      'Error { message = "renews-iroh rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if std.array.length inline_bot_passwords > 0 then
      'Error { message = "renews-iroh rejects inline bot password field; use password_file via LoadCredential" }
    else if !(is_absolute_path cfg.state_dir) then
      'Error { message = "renews-iroh state_dir must be an absolute path" }
    else if !(is_loopback_addr_port cfg.listen_address) then
      'Error { message = "renews-iroh listen_address must be loopback-only (127.0.0.1:<port> or [::1]:<port>)" }
    else if std.record.has_field "iroh_bind_address" cfg && !(is_addr_port cfg.iroh_bind_address) then
      'Error { message = "renews-iroh iroh_bind_address must be a non-wildcard <address>:<port> with port 1..65535" }
    else if !(cfg.relays) && std.array.length cfg.relay_urls > 0 then
      'Error { message = "renews-iroh relay_urls requires relays = true" }
    else if std.record.has_field "secret_key_file" cfg && credentials.is_forbidden_secret_path cfg.secret_key_file then
      'Error { message = "renews-iroh secret_key_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.record.has_field "secret_key_file" cfg && !(is_secret_file_path cfg.secret_key_file) then
      'Error { message = "renews-iroh secret_key_file must be an absolute non-store path" }
    else if std.array.length bad_allowed_peers > 0 then
      'Error { message = "renews-iroh allowed_peers values must be 64-hex Ed25519 endpoint ids" }
    else if std.array.length bad_admin_peers > 0 then
      'Error { message = "renews-iroh admin_peers values must be 64-hex Ed25519 endpoint ids" }
    else if std.array.length bad_bot_names > 0 then
      'Error { message = "renews-iroh bots names must match [A-Za-z0-9._-]+ (systemd credential names)" }
    else if std.array.length forbidden_bot_files > 0 then
      'Error { message = "renews-iroh bots.<name>.password_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.array.length bad_bot_files > 0 then
      'Error { message = "renews-iroh bots.<name>.password_file must be an absolute non-store path" }
    else if cfg.retention_days <= 0 then
      'Error { message = "renews-iroh retention_days must be positive" }
    else if cfg.join_requests.per_endpoint_per_hour <= 0
    || cfg.join_requests.global_per_hour <= 0
    || cfg.join_requests.max_pending <= 0
    || cfg.join_requests.ttl_days <= 0 then
      'Error { message = "renews-iroh join_requests limits must be positive" }
    else
      fleet.validate_gossip_bootstrap "renews-iroh" cfg
  in
  let default_admin_peers = {
    grokbot-admin = "bc107ccce7c689737c822e4c1815a71afa74b33edecb5e5a49c7cf0781132bc8",
  }
  in
  let default_bots = {
    "ada-grok" = { password_file = "/run/artifacts/renews-bot-passwords/ada-grok" },
    "britton-grok" = { password_file = "/run/artifacts/renews-bot-passwords/britton-grok" },
  }
  in
  let format_peer_list = fleet.format_peer_list in
  let state_dir_basename = fleet.state_dir_basename in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/renews-iroh",
        description = "Native OnixOS Renews NNTP server over Iroh (renews-iroh.service) running as static renews:renews with loopback-only NNTP, LoadCredential bot passwords, join requests, peer allowlists, and zero open firewall ports.",
        categories = ["nntp", "iroh", "bots"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use inputs.renews.nixosModules.renews-iroh and machines/aspen1/configuration.nix; this module emits the native OnixOS systemd-host renews-iroh.service unit, static renews user/group, TOML config, and pure-Nushell init script.",
          },
        ],
      },
      packages = [
        "coreutils",
        "nushell",
        "renews",
      ],
      roles.host = {
        service_user
          | doc "Static system user owning /var/lib/renews and running renews-iroh.service (DynamicUser is disabled)."
          | onix.UnixName
          | default
          = "renews",
        service_group
          | doc "Primary system group for the static renews user."
          | onix.UnixName
          | default
          = "renews",
        site_name
          | doc "Hostname used in generated NNTP Message-IDs (defaults to <machine_name>.bots.local when omitted)."
          | onix.NonEmptyString
          | optional,
        state_dir
          | doc "Durable state directory preserving news.db, auth.db, peers.db, iroh.key, and iroh.ticket."
          | AbsolutePath
          | default
          = "/var/lib/renews",
        listen_address
          | doc "Loopback-only plain NNTP bind address (127.0.0.1:119 by default; privileged ports receive CAP_NET_BIND_SERVICE)."
          | LoopbackAddrPort
          | default
          = "127.0.0.1:119",
        iroh_bind_address
          | doc "Optional fixed UDP <address>:<port> for the Iroh endpoint (omitted lets Iroh bind an ephemeral port)."
          | AddrPort
          | optional,
        relays
          | doc "Use Iroh relays and address lookup so remote bots reach the server with zero open firewall ports."
          | Bool
          | default
          = true,
        relay_urls
          | doc "Optional custom Iroh relay URLs (requires relays = true)."
          | Array onix.NonEmptyString
          | default
          = [],
        secret_key_file
          | doc "Optional absolute non-store path to a 32-byte Ed25519 Iroh secret key loaded via LoadCredential=iroh-key."
          | SecretFilePath
          | optional,
        gossip_enable
          | doc "Announce accepted articles as signed headers over iroh-gossip."
          | Bool
          | default
          = true,
        self_endpoint_id
          | doc "Optional 64-hex Ed25519 Iroh EndpointId of this host; rejected if also listed in gossip_bootstrap_peers (prevents self-only SPOF)."
          | Hex64
          | optional,
        gossip_bootstrap_peers
          | doc "Map of remote peer host label to distinct 64-hex Ed25519 Iroh EndpointId for multi-host iroh-gossip replication bootstrap (merged into allowed_peers)."
          | { _ : Hex64 }
          | default
          = {},
        ha_replication
          | doc "Enforce >= 3-host HA gossip replication (requires gossip_enable = true, explicit self_endpoint_id, and >= 2 distinct remote gossip_bootstrap_peers)."
          | Bool
          | default
          = false,
        groups
          | doc "Newsgroups ensured on startup via `renews admin add-group`."
          | Array onix.NonEmptyString
          | default
          = ["bots.general", "bots.announce"],
        group_descriptions
          | doc "Optional one-line descriptions applied to startup newsgroups."
          | { _ : onix.NonEmptyString }
          | default
          = {},
        bots_can_create_groups
          | doc "Allow authenticated bot accounts to issue NEWGROUP matching group_prefixes."
          | Bool
          | default
          = true,
        group_prefixes
          | doc "Allowed newsgroup name prefixes for NEWGROUP (empty string \"\" matches every valid group name)."
          | Array String
          | default
          = [""],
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
          | doc "Map of human/bot label to 64-hex Ed25519 Iroh EndpointId allowed to connect (empty rejects unknown peers until approved)."
          | { _ : Hex64 }
          | default
          = {},
        admin_peers
          | doc "Map of admin label to 64-hex Ed25519 Iroh EndpointId allowed on /onix/nntp-admin/1."
          | { _ : Hex64 }
          | default
          = default_admin_peers,
        join_requests
          | doc "Join request channel (/onix/nntp-join/1) settings."
          | (fleet.JoinRequestsConfig onix true)
          | default
          = {},
        bots
          | doc "Map of NNTP username to `{ password_file }` loaded via systemd LoadCredential=bot-<name>."
          | { _ : fleet.BotConfig }
          | default
          = default_bots,
        extra_config
          | doc "Optional extra TOML lines appended to /etc/renews-iroh/renews.toml."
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
          "%{args.machine_name}.bots.local"
      in
      let config_path = "/etc/renews-iroh/renews.toml" in
      let init_script_path = "/etc/renews-iroh/init.nu" in
      let listen_port = extract_port cfg.listen_address in
      let needs_bind_cap = listen_port > 0 && listen_port < 1024 in
      let has_secret_key = std.record.has_field "secret_key_file" cfg in
      let state_dir_name = state_dir_basename cfg.state_dir in
      let group_prefixes_toml =
        cfg.group_prefixes
        |> std.array.map toml_str
        |> std.string.join ", "
      in
      let bind_addr_line =
        if std.record.has_field "iroh_bind_address" cfg then
          "\nbind_addr = %{toml_str cfg.iroh_bind_address}"
        else
          ""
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
          localhost_tcp = true%{bind_addr_line}%{relay_lines}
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
      let key_install_line =
        if has_secret_key then
          "^%{p.coreutils}/bin/install -m 0600 ($cred_dir | path join \"iroh-key\") ($state_dir | path join \"iroh.key\")\n"
        else
          ""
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
      let cred_dir_binding =
        if has_secret_key || std.array.length sorted_bot_names > 0 then
          "let cred_dir = $env.CREDENTIALS_DIRECTORY\n"
        else
          ""
      in
      let init_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Prepare renews-iroh database schema, groups, and credential-backed bot accounts.
          let state_dir = %{nu_quote cfg.state_dir}
          let config_path = %{nu_quote config_path}
        "%
        ++ "\n%{cred_dir_binding}%{key_install_line}^%{p.renews}/bin/renews --config $config_path --init"
        ++ (if group_init_lines != "" then "\n%{group_init_lines}" else "")
        ++ (if bot_init_lines != "" then "\n%{bot_init_lines}" else "")
        ++ "\n"
      in
      let load_credentials =
        (
          sorted_bot_names
          |> std.array.map (fun user =>
            let bot = std.record.get user cfg.bots in
            (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "bot-%{user}" bot.password_file).directive
          )
        )
        @ (
          if has_secret_key then
            [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "iroh-key" cfg.secret_key_file).directive]
          else
            []
        )
      in
      let cred_opts =
        if std.array.length load_credentials > 0 then
          { LoadCredential = load_credentials }
        else
          {}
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
      let artifact_specs =
        (if has_secret_key then [{ path = cfg.secret_key_file, secret = true }] else [])
        @ (
          sorted_bot_names
          |> std.array.map (fun user =>
            let bot = std.record.get user cfg.bots in
            { path = bot.password_file, secret = true }
          )
        )
      in
      {
        output =
          {
            host = {
              packages = [p.renews, p.nushell],
              users."%{cfg.service_user}" = {
                group = cfg.service_group,
                home = cfg.state_dir,
                description = "Renews NNTP server over Iroh",
              },
              groups."%{cfg.service_group}" = {},
              tmpfiles = [
                "d %{cfg.state_dir} 0700 %{cfg.service_user} %{cfg.service_group} -",
              ],
              files = {
                "renews-iroh/renews.toml".text = renews_toml,
                "renews-iroh/init.nu" = {
                  text = init_script,
                  mode = "0755",
                },
              },
              units."renews-iroh.service" = {
                sections = {
                  Unit =
                    {
                      Description = "Renews NNTP server (iroh, renews-iroh)",
                    }
                    & credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"],
                  Service =
                    {
                      Type = "simple",
                      DynamicUser = "false",
                      User = cfg.service_user,
                      Group = cfg.service_group,
                      UMask = "0077",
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
                      ReadWritePaths = [cfg.state_dir],
                    }
                    & state_dir_opts
                    & cap_opts
                    & cred_opts,
                },
                wanted_by = ["multi-user.target"],
              },
              # Zero open firewall ports: plain NNTP is loopback-only and Iroh needs no public port.
              firewall = {
                allowed_tcp_ports = [],
                allowed_udp_ports = [],
              },
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        renews = "/nix/store/00000000000000000000000000000000-renews",
      }
      in
      let run_output = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "renews-iroh",
              role_name = 'host,
              instance_name = "renews-iroh",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let run = fun machine overrides => (run_output machine overrides).host | onix.host.HostOutput in
      let aspen1_out = run_output "aspen1" {} in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let unpriv =
        run
          "aspen1"
          {
            listen_address | force = "127.0.0.1:2119",
            secret_key_file = "/run/artifacts/renews-iroh/iroh-key",
            allowed_peers | force = {
              "ada-grok" = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
            },
          }
      in
      let ha_replicated =
        run
          "britton-desktop"
          {
            self_endpoint_id = fleet.default_swarm_replication_peers."britton-desktop",
            gossip_bootstrap_peers | force = {
              aspen2 = fleet.default_swarm_replication_peers.aspen2,
              aspen3 = fleet.default_swarm_replication_peers.aspen3,
            },
            ha_replication | force = true,
          }
      in
      let ha_toml = ha_replicated.files."renews-iroh/renews.toml".text in
      let unit = aspen1.units."renews-iroh.service" in
      let svc = unit.sections.Service in
      let unpriv_svc = unpriv.units."renews-iroh.service".sections.Service in
      let toml = aspen1.files."renews-iroh/renews.toml".text in
      let init_nu = aspen1.files."renews-iroh/init.nu".text in
      let plain_cfg = {
        service_user = "renews",
        service_group = "renews",
        state_dir = "/var/lib/renews",
        listen_address = "127.0.0.1:119",
        relays = true,
        relay_urls = [],
        gossip_enable = true,
        gossip_bootstrap_peers = {},
        ha_replication = false,
        groups = ["bots.general", "bots.announce"],
        group_descriptions = {},
        bots_can_create_groups = true,
        group_prefixes = [""],
        group_creates_per_day = 0,
        max_groups = 0,
        retention_days = 30,
        post_rate_per_minute = 0,
        post_burst = 3,
        allowed_peers = {},
        admin_peers = default_admin_peers,
        join_requests = {
          enable = true,
          per_endpoint_per_hour = 6,
          global_per_hour = 60,
          max_pending = 100,
          ttl_days = 7,
        },
        bots = default_bots,
        extra_config = "",
      }
      in
      [
        # Positive: static renews:renews user, DynamicUser disabled, privileged port 119 cap
        std.record.has_field "renews-iroh.service" aspen1.units,
        unit.wanted_by == ["multi-user.target"],
        svc.DynamicUser == "false",
        svc.User == "renews",
        svc.Group == "renews",
        svc.StateDirectory == "renews",
        svc.CapabilityBoundingSet == ["CAP_NET_BIND_SERVICE"],
        svc.AmbientCapabilities == ["CAP_NET_BIND_SERVICE"],
        svc.ProtectSystem == "strict",
        svc.NoNewPrivileges == "true",
        aspen1.users.renews.group == "renews",
        aspen1.users.renews.home == "/var/lib/renews",
        std.record.has_field "renews" aspen1.groups,
        aspen1.tmpfiles == ["d /var/lib/renews 0700 renews renews -"],

        # Positive: LoadCredential for britton-grok and ada-grok
        svc.LoadCredential == [
          "bot-ada-grok:/run/artifacts/renews-bot-passwords/ada-grok",
          "bot-britton-grok:/run/artifacts/renews-bot-passwords/britton-grok",
        ],
        aspen1_out.artifacts."renews-bot-passwords".files."ada-grok".secret,
        aspen1_out.artifacts."renews-bot-passwords".files."britton-grok".secret,
        credentials.assert_no_dangling_credentials aspen1_out,

        # Positive: TOML config parity with machines/aspen1/configuration.nix
        std.string.contains "addr = \"127.0.0.1:119\"" toml,
        std.string.contains "site_name = \"aspen1.bots.local\"" toml,
        std.string.contains "db_path = \"sqlite:///var/lib/renews/news.db\"" toml,
        std.string.contains "group_prefixes = [ \"\" ]" toml,
        std.string.contains "group_creates_per_day = 0" toml,
        std.string.contains "max_groups = 0" toml,
        std.string.contains "post_rate_per_minute = 0" toml,
        std.string.contains "bc107ccce7c689737c822e4c1815a71afa74b33edecb5e5a49c7cf0781132bc8" toml,
        std.string.contains "[iroh.join_requests]\nenable = true" toml,

        # Positive: pure Nushell init script (zero bash/sh)
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" init_nu,
        std.string.contains "admin add-group \"bots.general\"" init_nu,
        std.string.contains "admin add-group \"bots.announce\"" init_nu,
        std.string.contains "admin add-user \"britton-grok\"" init_nu,
        std.string.contains "admin add-user \"ada-grok\"" init_nu,
        !(std.string.contains "/bin/sh" init_nu),
        !(std.string.contains "/bin/bash" init_nu),

        # Positive: zero open firewall ports (Iroh-only)
        aspen1.firewall.allowed_tcp_ports == [],
        aspen1.firewall.allowed_udp_ports == [],

        # Positive: unprivileged port drops CAP_NET_BIND_SERVICE and optional secret_key_file loads credential
        unpriv_svc.CapabilityBoundingSet == "",
        unpriv_svc.AmbientCapabilities == "",
        std.array.elem "iroh-key:/run/artifacts/renews-iroh/iroh-key" unpriv_svc.LoadCredential,
        std.string.contains "iroh.key" unpriv.files."renews-iroh/init.nu".text,
        std.string.contains "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" unpriv.files."renews-iroh/renews.toml".text,

        # Positive: HA multi-host gossip bootstrap peers (britton-desktop + aspen2 + aspen3)
        std.string.contains "bootstrap_peers = [" ha_toml,
        std.string.contains fleet.default_swarm_replication_peers.aspen2 ha_toml,
        std.string.contains fleet.default_swarm_replication_peers.aspen3 ha_toml,
        !(std.string.contains fleet.default_swarm_replication_peers."britton-desktop" ha_toml),

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_cfg
            & {
              self_endpoint_id = fleet.default_swarm_replication_peers."britton-desktop",
              gossip_bootstrap_peers | force = {
                aspen2 = fleet.default_swarm_replication_peers.aspen2,
                aspen3 = fleet.default_swarm_replication_peers.aspen3,
              },
              ha_replication | force = true,
            }
          )
        ),
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_cfg
              & {
                self_endpoint_id = fleet.default_swarm_replication_peers."britton-desktop",
                gossip_bootstrap_peers | force = {
                  self = fleet.default_swarm_replication_peers."britton-desktop",
                  aspen2 = fleet.default_swarm_replication_peers.aspen2,
                },
                ha_replication | force = true,
              }
            )
          )
          "must not include self_endpoint_id",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_cfg
              & {
                self_endpoint_id = fleet.default_swarm_replication_peers."britton-desktop",
                gossip_bootstrap_peers | force = {
                  aspen2 = fleet.default_swarm_replication_peers.aspen2,
                  aspen2_dup = fleet.default_swarm_replication_peers.aspen2,
                },
                ha_replication | force = true,
              }
            )
          )
          "must be distinct",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_cfg
              & {
                self_endpoint_id = fleet.default_swarm_replication_peers."britton-desktop",
                gossip_bootstrap_peers | force = {
                  aspen2 = fleet.default_swarm_replication_peers.aspen2,
                },
                ha_replication | force = true,
              }
            )
          )
          "at least 2 distinct remote gossip_bootstrap_peers",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_cfg
              & {
                gossip_bootstrap_peers | force = {
                  aspen2 = fleet.default_swarm_replication_peers.aspen2,
                  aspen3 = fleet.default_swarm_replication_peers.aspen3,
                },
                ha_replication | force = true,
              }
            )
          )
          "requires self_endpoint_id",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_cfg
              & {
                gossip_enable | force = false,
                gossip_bootstrap_peers | force = {
                  aspen2 = fleet.default_swarm_replication_peers.aspen2,
                },
              }
            )
          )
          "requires gossip_enable = true",
        onix.testing.assert_error_contains
          (
            _validate_settings_impl (
              plain_cfg
              & {
                gossip_bootstrap_peers | force = {
                  bad = "not-64-hex",
                },
              }
            )
          )
          "64-hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { password = "inline-secret" }))
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { secret_key = "inline-key" }))
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bots | force = { bad = { password_file = "/run/artifacts/x", password = "nope" } } }))
          "inline bot password",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { listen_address | force = "0.0.0.0:119" }))
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { admin_peers | force = { bad = "short" } }))
          "64-hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bots | force = { bad = { password_file = "/nix/store/aaaa-pw" } } }))
          "non-store path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { relays | force = false, relay_urls | force = ["https://relay.example.com"] }))
          "requires relays = true",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { secret_key_file = "/run/secrets/vars/renews-iroh/iroh-key" }))
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
