# Native OnixOS Matrix Synapse homeserver (`matrix-synapse.service`):
#
# Preserves durable state under `/var/lib/matrix-synapse` owned by static
# `matrix-synapse:matrix-synapse`, binds its HTTP listener strictly to loopback
# (`127.0.0.1:8008`) for Cloudflare Tunnel / local reverse-proxy termination,
# renders `/etc/matrix-synapse/homeserver.yaml` referencing runtime/sops
# `registration_shared_secret_path` and `signing_key_path` (never inline
# secrets), emits `.well-known/matrix/{server,client}` manifests for
# `onix.computer` / `matrix.onix.computer`, and uses pure Nushell for
# `ExecStartPre` credential staging and key initialization (zero `.sh`/`.py`).
#
# Parity target: modules/matrix-synapse-cf/default.nix +
# clan-core clanServices/matrix-synapse + inventory/services/services.ncl.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let is_loopback_address = fun addr =>
    std.is_string addr && (addr == "127.0.0.1" || addr == "::1")
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_dns_name = fun v =>
    std.is_string v
    && std.string.is_match "^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)+$" v
  in
  let LoopbackAddress = std.contract.from_predicate is_loopback_address in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let DnsName = std.contract.from_predicate is_dns_name in
  let DatabaseBackend = [| 'psycopg2, 'sqlite3 |] in
  let TrustedKeyServer = {
    server_name | DnsName,
  }
  in
  let forbidden_secret_settings = [
    "registration_shared_secret",
    "macaroon_secret_key",
    "form_secret",
    "signing_key",
    "turn_shared_secret",
    "password",
    "client_secret",
  ]
  in
  let _validate_settings_impl = fun cfg =>
    let bad_binds =
      cfg.bind_addresses
      |> std.array.filter (fun addr => !(is_loopback_address addr))
    in
    let forbidden_extra_configs =
      cfg.extra_config_files
      |> std.array.filter credentials.is_forbidden_secret_path
    in
    let bad_extra_configs =
      cfg.extra_config_files
      |> std.array.filter (fun p => !(credentials.is_valid_secret_path p))
    in
    let leaked_keys =
      std.record.fields cfg.extra_settings
      |> std.array.filter (fun k => std.array.elem k forbidden_secret_settings)
    in
    if !(is_dns_name cfg.server_name) then
      'Error { message = "matrix-synapse server_name must be a valid DNS domain, got '%{cfg.server_name}'" }
    else if !(is_dns_name cfg.app_domain) then
      'Error { message = "matrix-synapse app_domain must be a valid DNS hostname, got '%{cfg.app_domain}'" }
    else if std.array.length cfg.bind_addresses == 0 then
      'Error { message = "matrix-synapse bind_addresses must contain at least one loopback address" }
    else if std.array.length bad_binds > 0 then
      'Error { message = "matrix-synapse requires loopback-only bind_addresses (127.0.0.1 or ::1), got: %{std.string.join ", " bad_binds}" }
    else if !(is_absolute_path cfg.data_dir) then
      'Error { message = "matrix-synapse data_dir must be an absolute path" }
    else if std.record.has_field "media_store_path" cfg && !(is_absolute_path cfg.media_store_path) then
      'Error { message = "matrix-synapse media_store_path must be an absolute path" }
    else if std.record.has_field "signing_key_path" cfg && !(is_absolute_path cfg.signing_key_path) then
      'Error { message = "matrix-synapse signing_key_path must be an absolute path" }
    else if credentials.is_forbidden_secret_path cfg.registration_shared_secret_path then
      'Error { message = "matrix-synapse registration_shared_secret_path rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if !(credentials.is_valid_secret_path cfg.registration_shared_secret_path) then
      'Error { message = "matrix-synapse registration_shared_secret_path must be a valid absolute secret path" }
    else if std.array.length forbidden_extra_configs > 0 then
      'Error { message = "matrix-synapse extra_config_files rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.array.length bad_extra_configs > 0 then
      'Error { message = "matrix-synapse extra_config_files entries must be valid absolute secret paths" }
    else if std.array.length leaked_keys > 0 then
      'Error { message = "matrix-synapse rejects inline secret keys in extra_settings (use extra_config_files or LoadCredential): %{std.string.join ", " leaked_keys}" }
    else
      'Ok
  in
  let dedup = fun xs =>
    xs
    |> std.array.fold_left
      (fun acc x => if std.array.elem x acc then acc else acc @ [x])
      []
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/matrix-synapse",
        description = "Native OnixOS Matrix Synapse homeserver (matrix-synapse.service) with static matrix-synapse:matrix-synapse state under /var/lib/matrix-synapse, loopback-only HTTP listener (127.0.0.1:8008), YAML config referencing sops secret paths, and federation/well-known manifests.",
        categories = ["messaging", "matrix", "federation"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use clan-core matrix-synapse + modules/matrix-synapse-cf; this module emits the native OnixOS systemd-host matrix-synapse.service unit, /etc/matrix-synapse/homeserver.yaml, well-known JSON files, and pure Nushell prepare script.",
          },
        ],
      },
      packages = [
        "coreutils",
        "matrix-synapse",
        "nushell",
      ],
      roles.host = {
        user
          | doc "Static system user owning data_dir and running matrix-synapse.service."
          | onix.UnixName
          | default
          = "matrix-synapse",
        group
          | doc "Static system group owning data_dir."
          | onix.UnixName
          | default
          = "matrix-synapse",
        server_name
          | doc "Matrix server_name / TLD suffixed after MXIDs (e.g. @brittonr:onix.computer)."
          | DnsName
          | default
          = "onix.computer",
        app_domain
          | doc "Public HTTPS hostname serving Synapse & Element (proxied through Cloudflare Tunnel)."
          | DnsName
          | default
          = "matrix.onix.computer",
        federation_port
          | doc "Public TLS federation port advertised in .well-known/matrix/server."
          | onix.Port
          | default
          = 443,
        identity_server_url
          | doc "Identity server base_url advertised in .well-known/matrix/client."
          | onix.NonEmptyString
          | default
          = "https://vector.im",
        bind_addresses
          | doc "Loopback-only listener bind addresses (strictly 127.0.0.1 and/or ::1)."
          | Array LoopbackAddress
          | default
          = ["127.0.0.1"],
        http_port
          | doc "Loopback HTTP listener port (proxied by nginx/Cloudflare Tunnel)."
          | onix.Port
          | default
          = 8008,
        x_forwarded
          | doc "Trust X-Forwarded-For headers from the local reverse proxy / tunnel."
          | Bool
          | default
          = true,
        federation_enabled
          | doc "Serve Matrix federation endpoints alongside client endpoints on the HTTP listener."
          | Bool
          | default
          = true,
        enable_registration
          | doc "Allow open public account registration (should remain false)."
          | Bool
          | default
          = false,
        report_stats
          | doc "Report anonymous usage statistics upstream."
          | Bool
          | default
          = false,
        data_dir
          | doc "Durable Synapse state directory (keys, uploads, local DB)."
          | AbsolutePath
          | default
          = "/var/lib/matrix-synapse",
        media_store_path
          | doc "Durable media store directory (defaults to <data_dir>/media_store)."
          | AbsolutePath
          | optional,
        signing_key_path
          | doc "Path to the homeserver Ed25519 signing key file (defaults to <data_dir>/homeserver.signing.key; never inline)."
          | AbsolutePath
          | optional,
        registration_shared_secret_path
          | doc "Path to the sops-decrypted registration_shared_secret passed via LoadCredential=registration-shared-secret (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/matrix-synapse/synapse-registration_shared_secret",
        database_backend
          | doc "Database backend: 'psycopg2 (PostgreSQL, matching aspen1) or 'sqlite3."
          | DatabaseBackend
          | default
          = 'psycopg2,
        database_name
          | doc "PostgreSQL database name when database_backend == 'psycopg2."
          | onix.NonEmptyString
          | default
          = "matrix-synapse",
        database_user
          | doc "PostgreSQL role name when database_backend == 'psycopg2."
          | onix.UnixName
          | default
          = "matrix-synapse",
        turn_uris
          | doc "TURN URIs advertised for WebRTC voice/video calls."
          | Array onix.NonEmptyString
          | default
          = [
            "turn:turn.matrix.org?transport=udp",
            "turn:turn.matrix.org?transport=tcp",
          ],
        trusted_key_servers
          | doc "Trusted federation key servers."
          | Array TrustedKeyServer
          | default
          = [
            { server_name = "matrix.org" },
          ],
        suppress_key_server_warning
          | doc "Suppress Synapse startup warning about matrix.org key server."
          | Bool
          | default
          = true,
        extra_config_files
          | doc "Additional secret or override YAML files passed via --config-path (e.g. /run/artifacts/matrix-synapse/secrets.yaml; rejects raw /run/secrets/...)."
          | Array credentials.SecretPath
          | default
          = [],
        extra_settings
          | doc "Additional non-secret homeserver.yaml settings merged into /etc/matrix-synapse/homeserver.yaml."
          | { _ : Dyn }
          | default
          = {},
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
      let resolved_media_store_path =
        if std.record.has_field "media_store_path" cfg then
          cfg.media_store_path
        else
          "%{cfg.data_dir}/media_store"
      in
      let resolved_signing_key_path =
        if std.record.has_field "signing_key_path" cfg then
          cfg.signing_key_path
        else
          "%{cfg.data_dir}/homeserver.signing.key"
      in
      let runtime_secret_path = "/run/matrix-synapse/registration-shared-secret" in
      let homeserver_yaml_path = "/etc/matrix-synapse/homeserver.yaml" in
      let log_yaml_path = "/etc/matrix-synapse/log.yaml" in
      let database_cfg =
        cfg.database_backend
        |> match {
          'psycopg2 => {
            name = "psycopg2",
            args = {
              user = cfg.database_user,
              database = cfg.database_name,
            },
          },
          'sqlite3 => {
            name = "sqlite3",
            args = {
              database = "%{cfg.data_dir}/homeserver.db",
            },
          },
        }
      in
      let listener_resources =
        [
          {
            names = ["client"],
            compress = true,
          },
        ]
        @ (
          if cfg.federation_enabled then
            [
              {
                names = ["federation"],
                compress = false,
              },
            ]
          else
            []
        )
      in
      let homeserver_config =
        {
          server_name = cfg.server_name,
          public_baseurl = "https://%{cfg.app_domain}/",
          pid_file = "/run/matrix-synapse/homeserver.pid",
          media_store_path = resolved_media_store_path,
          signing_key_path = resolved_signing_key_path,
          registration_shared_secret_path = runtime_secret_path,
          log_config = log_yaml_path,
          enable_registration = cfg.enable_registration,
          report_stats = cfg.report_stats,
          database = database_cfg,
          turn_uris = cfg.turn_uris,
          trusted_key_servers = cfg.trusted_key_servers,
          suppress_key_server_warning = cfg.suppress_key_server_warning,
          listeners = [
            {
              port = cfg.http_port,
              bind_addresses = cfg.bind_addresses,
              type = "http",
              tls = false,
              x_forwarded = cfg.x_forwarded,
              resources = listener_resources,
            },
          ],
        }
        & cfg.extra_settings
      in
      let homeserver_yaml = (std.serialize 'Yaml homeserver_config) ++ "\n" in
      let log_yaml =
        (
          std.serialize 'Yaml {
            version = 1,
            formatters = {
              precise = {
                format = "%(asctime)s - %(name)s - %(lineno)d - %(levelname)s - %(request)s - %(message)s",
              },
            },
            handlers = {
              console = {
                class = "logging.StreamHandler",
                formatter = "precise",
              },
            },
            loggers = {
              synapse = {
                level = "INFO",
              },
            },
            root = {
              level = "INFO",
              handlers = ["console"],
            },
            disable_existing_loggers = false,
          }
        )
        ++ "\n"
      in
      let well_known_server_json =
        (
          std.serialize 'Json {
            "m.server" = "%{cfg.app_domain}:%{std.to_string cfg.federation_port}",
          }
        )
        ++ "\n"
      in
      let well_known_client_json =
        (
          std.serialize 'Json {
            "m.homeserver" = {
              base_url = "https://%{cfg.app_domain}",
            },
            "m.identity_server" = {
              base_url = cfg.identity_server_url,
            },
          }
        )
        ++ "\n"
      in
      let prepare_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Stage sops-decrypted registration_shared_secret from systemd LoadCredential
          # into /run/matrix-synapse and initialize signing keys when absent.
          let cred_dir = ($env.CREDENTIALS_DIRECTORY)
          let secret_src = ($cred_dir | path join "registration-shared-secret")
          let secret_dst = %{nu_quote runtime_secret_path}
          let signing_key = %{nu_quote resolved_signing_key_path}

          if not ($secret_src | path exists) {
            print -e $"matrix-synapse: missing registration-shared-secret credential: ($secret_src)"
            exit 1
          }

          ^%{p.coreutils}/bin/install -m 0400 $secret_src $secret_dst

          if not ($signing_key | path exists) {
            ^%{p."matrix-synapse"}/bin/synapse_homeserver --config-path %{nu_quote homeserver_yaml_path} --keys-directory %{nu_quote cfg.data_dir} --generate-keys
          }

          if ($signing_key | path exists) {
            ^%{p.coreutils}/bin/chmod 0600 $signing_key
          }
        "%
      in
      let is_socket_mode = cfg.credentials_mode == 'socket in
      let indexed_extra_configs =
        cfg.extra_config_files
        |> std.array.map_with_index (fun idx cfg_path => {
          cred_name = "extra-config-%{std.to_string idx}",
          path = cfg_path,
          use_socket = is_socket_mode && credentials.is_artifact_path cfg_path,
        })
      in
      let effective_extra_config_paths =
        indexed_extra_configs
        |> std.array.map (fun item =>
          if item.use_socket then "%d/%{item.cred_name}" else item.path
        )
      in
      let extra_config_load_credentials =
        indexed_extra_configs
        |> std.array.filter (fun item => item.use_socket)
        |> std.array.map (fun item =>
          (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket item.cred_name item.path).directive
        )
      in
      let config_path_args =
        ([homeserver_yaml_path] @ effective_extra_config_paths)
        |> std.array.flat_map (fun path => ["--config-path", shell_arg path])
      in
      let exec_start =
        (["%{p."matrix-synapse"}/bin/synapse_homeserver"] @ config_path_args @ ["--keys-directory", shell_arg cfg.data_dir])
        |> std.string.join " "
      in
      let has_postgres = cfg.database_backend == 'psycopg2 in
      let unit_after =
        credentials.append_unit_dep
          cfg.credentials_mode
          (["network-online.target"] @ (if has_postgres then ["postgresql.target"] else []))
      in
      let unit_wants =
        credentials.append_unit_dep cfg.credentials_mode ["network-online.target"]
      in
      let unit_requires_opt =
        if has_postgres then { Requires = ["postgresql.target"] } else {}
      in
      let load_credentials =
        [
          (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "registration-shared-secret" cfg.registration_shared_secret_path).directive,
        ]
        @ extra_config_load_credentials
      in
      let state_dir_opts =
        if cfg.data_dir == "/var/lib/matrix-synapse" then
          {
            StateDirectory = "matrix-synapse",
            StateDirectoryMode = "0700",
          }
        else
          {}
      in
      let rw_paths = dedup [cfg.data_dir, resolved_media_store_path] in
      let artifact_specs =
        [{ path = cfg.registration_shared_secret_path, secret = true }]
        @ (cfg.extra_config_files |> std.array.map (fun cfg_path => { path = cfg_path, secret = true }))
      in
      {
        output =
          {
            host = {
              packages = [p."matrix-synapse", p.nushell],
              users."%{cfg.user}" = {
                group = cfg.group,
                home = cfg.data_dir,
                description = "Matrix Synapse homeserver",
              },
              groups."%{cfg.group}" = {},
              tmpfiles =
                dedup [
                  "d %{cfg.data_dir} 0700 %{cfg.user} %{cfg.group} -",
                  "d %{resolved_media_store_path} 0700 %{cfg.user} %{cfg.group} -",
                ],
              files = {
                "matrix-synapse/homeserver.yaml" = {
                  text = homeserver_yaml,
                  mode = "0640",
                  user = "root",
                  group = cfg.group,
                },
                "matrix-synapse/log.yaml" = {
                  text = log_yaml,
                  mode = "0640",
                  user = "root",
                  group = cfg.group,
                },
                "matrix-synapse/prepare.nu" = {
                  text = prepare_script,
                  mode = "0755",
                },
                "matrix-synapse/well-known/server".text = well_known_server_json,
                "matrix-synapse/well-known/client".text = well_known_client_json,
              },
              units."matrix-synapse.service" = {
                sections = {
                  Unit =
                    {
                      Description = "Matrix Synapse homeserver (%{cfg.server_name})",
                      After = unit_after,
                      Wants = unit_wants,
                      X-Restart-Triggers = std.hash 'Sha256 (homeserver_yaml ++ log_yaml),
                    }
                    & unit_requires_opt,
                  Service =
                    {
                      Type = "notify",
                      User = cfg.user,
                      Group = cfg.group,
                      WorkingDirectory = cfg.data_dir,
                      RuntimeDirectory = "matrix-synapse",
                      RuntimeDirectoryMode = "0750",
                      RuntimeDirectoryPreserve = "true",
                      LoadCredential = load_credentials,
                      ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/matrix-synapse/prepare.nu",
                      ExecStart = exec_start,
                      ExecReload = "%{p.coreutils}/bin/kill -HUP $MAINPID",
                      Restart = "on-failure",
                      RestartSec = "5",
                      UMask = "0077",
                      CapabilityBoundingSet = "",
                      LockPersonality = "true",
                      NoNewPrivileges = "true",
                      PrivateDevices = "true",
                      PrivateTmp = "true",
                      PrivateUsers = "true",
                      ProcSubset = "pid",
                      ProtectClock = "true",
                      ProtectControlGroups = "true",
                      ProtectHome = "true",
                      ProtectHostname = "true",
                      ProtectKernelLogs = "true",
                      ProtectKernelModules = "true",
                      ProtectKernelTunables = "true",
                      ProtectProc = "invisible",
                      ProtectSystem = "strict",
                      ReadWritePaths = rw_paths,
                      RemoveIPC = "true",
                      RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
                      RestrictNamespaces = "true",
                      RestrictRealtime = "true",
                      RestrictSUIDSGID = "true",
                      SystemCallArchitectures = "native",
                      SystemCallFilter = ["@system-service", "~@resources", "~@privileged"],
                    }
                    & state_dir_opts,
                },
                wanted_by = ["multi-user.target"],
              },
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        "matrix-synapse" = "/nix/store/00000000000000000000000000000000-matrix-synapse",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run_output = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "matrix-synapse",
              role_name = 'host,
              instance_name = "matrix-synapse",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let run = fun overrides => (run_output overrides).host | onix.host.HostOutput in
      let aspen1_out = run_output {} in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let sqlite_mode =
        run {
          database_backend | force = 'sqlite3,
          federation_enabled | force = false,
          extra_config_files = ["/run/artifacts/matrix-synapse/extra-secrets.yaml"],
        }
      in
      let unit = aspen1.units."matrix-synapse.service" in
      let hs_yaml = aspen1.files."matrix-synapse/homeserver.yaml".text in
      let hs = std.deserialize 'Yaml hs_yaml in
      let wk_server = std.deserialize 'Json aspen1.files."matrix-synapse/well-known/server".text in
      let wk_client = std.deserialize 'Json aspen1.files."matrix-synapse/well-known/client".text in
      let prepare_nu = aspen1.files."matrix-synapse/prepare.nu".text in
      let all_file_keys = std.record.fields aspen1.files in
      let plain_cfg = {
        user = "matrix-synapse",
        group = "matrix-synapse",
        server_name = "onix.computer",
        app_domain = "matrix.onix.computer",
        federation_port = 443,
        identity_server_url = "https://vector.im",
        bind_addresses = ["127.0.0.1"],
        http_port = 8008,
        x_forwarded = true,
        federation_enabled = true,
        enable_registration = false,
        report_stats = false,
        data_dir = "/var/lib/matrix-synapse",
        registration_shared_secret_path = "/run/artifacts/matrix-synapse/synapse-registration_shared_secret",
        database_backend = 'psycopg2,
        database_name = "matrix-synapse",
        database_user = "matrix-synapse",
        turn_uris = ["turn:turn.matrix.org?transport=udp", "turn:turn.matrix.org?transport=tcp"],
        trusted_key_servers = [{ server_name = "matrix.org" }],
        suppress_key_server_warning = true,
        extra_config_files = [],
        extra_settings = {},
      }
      in
      [
        # Positive: static user/group & durable state preservation
        aspen1.users."matrix-synapse".group == "matrix-synapse",
        aspen1.users."matrix-synapse".home == "/var/lib/matrix-synapse",
        std.record.has_field "matrix-synapse" aspen1.groups,
        aspen1.tmpfiles
        == [
          "d /var/lib/matrix-synapse 0700 matrix-synapse matrix-synapse -",
          "d /var/lib/matrix-synapse/media_store 0700 matrix-synapse matrix-synapse -",
        ],

        # Positive: unit, loopback listener, LoadCredential & Postgres ordering
        unit.wanted_by == ["multi-user.target"],
        unit.sections.Unit.After == ["network-online.target", "postgresql.target"],
        unit.sections.Unit.Requires == ["postgresql.target"],
        unit.sections.Service.Type == "notify",
        unit.sections.Service.User == "matrix-synapse",
        unit.sections.Service.Group == "matrix-synapse",
        unit.sections.Service.StateDirectory == "matrix-synapse",
        unit.sections.Service.LoadCredential == ["registration-shared-secret:/run/artifacts/matrix-synapse/synapse-registration_shared_secret"],
        aspen1_out.artifacts."matrix-synapse".files."synapse-registration_shared_secret".secret,
        credentials.assert_no_dangling_credentials aspen1_out,
        unit.sections.Service.ExecStartPre == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/matrix-synapse/prepare.nu",
        unit.sections.Service.ExecStart == "/nix/store/00000000000000000000000000000000-matrix-synapse/bin/synapse_homeserver --config-path /etc/matrix-synapse/homeserver.yaml --keys-directory /var/lib/matrix-synapse",
        unit.sections.Service.ProtectSystem == "strict",
        unit.sections.Service.NoNewPrivileges == "true",
        aspen1.firewall.allowed_tcp_ports == [],
        aspen1.firewall.allowed_udp_ports == [],

        # Positive: homeserver.yaml parity & zero inline secrets
        hs.server_name == "onix.computer",
        hs.public_baseurl == "https://matrix.onix.computer/",
        hs.signing_key_path == "/var/lib/matrix-synapse/homeserver.signing.key",
        hs.registration_shared_secret_path == "/run/matrix-synapse/registration-shared-secret",
        hs.database.name == "psycopg2",
        hs.database.args.database == "matrix-synapse",
        hs.enable_registration == false,
        (std.array.first hs.listeners).port == 8008,
        (std.array.first hs.listeners).bind_addresses == ["127.0.0.1"],
        (std.array.first hs.listeners).x_forwarded == true,
        std.array.length (std.array.first hs.listeners).resources == 2,
        !(std.record.has_field "registration_shared_secret" hs),
        !(std.record.has_field "macaroon_secret_key" hs),

        # Positive: well-known federation & client discovery manifests
        wk_server."m.server" == "matrix.onix.computer:443",
        wk_client."m.homeserver".base_url == "https://matrix.onix.computer",
        wk_client."m.identity_server".base_url == "https://vector.im",

        # Positive: sqlite3 mode, extra_config_files, federation off
        sqlite_mode.units."matrix-synapse.service".sections.Unit.After == ["network-online.target"],
        !(std.record.has_field "Requires" sqlite_mode.units."matrix-synapse.service".sections.Unit),
        std.string.contains "--config-path /run/artifacts/matrix-synapse/extra-secrets.yaml" sqlite_mode.units."matrix-synapse.service".sections.Service.ExecStart,
        std.array.length (std.array.first (std.deserialize 'Yaml sqlite_mode.files."matrix-synapse/homeserver.yaml".text).listeners).resources == 1,

        # Positive: pure Nushell (zero .sh/.py)
        !(all_file_keys |> std.array.any (fun k => std.string.is_match "\\.(sh|py)$" k)),
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" prepare_nu,
        !(std.string.contains "/bin/sh" prepare_nu),
        !(std.string.contains "/bin/bash" prepare_nu),

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bind_addresses | force = ["0.0.0.0"] }))
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bind_addresses | force = [] }))
          "at least one loopback",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { extra_settings | force = { registration_shared_secret = "leaked" } }))
          "inline secret keys",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { server_name | force = "not a domain" }))
          "valid DNS domain",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { data_dir | force = "relative/synapse" }))
          "absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { registration_shared_secret_path | force = "/run/secrets/vars/matrix-synapse/synapse-registration_shared_secret" }))
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
