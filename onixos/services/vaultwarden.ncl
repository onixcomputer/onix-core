# Native OnixOS Vaultwarden password manager (`vaultwarden.service`):
#
# Preserves durable state under /var/lib/vaultwarden owned by static
# `vaultwarden:vaultwarden`, binds Rocket strictly to loopback (default
# `127.0.0.1:8222`) for Cloudflare Tunnel / local reverse-proxy termination,
# loads the sops-decrypted admin token via systemd `LoadCredential` (never
# inline secrets), renders non-secret settings to `/etc/vaultwarden/vaultwarden.env`,
# and applies full systemd sandboxing matching NixOS `services.vaultwarden`.
#
# Parity target: modules/vaultwarden/default.nix + schema.ncl +
# inventory/services/services.ncl (`brittonr-vault` on aspen1).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let is_loopback_address = fun addr =>
    std.is_string addr && (addr == "127.0.0.1" || addr == "::1")
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_http_url = fun v =>
    std.is_string v && std.string.is_match "^https?://[^\\s\\n\\r]+$" v
  in
  let is_env_key = fun v =>
    std.is_string v && std.string.is_match "^[A-Z][A-Z0-9_]*$" v
  in
  let is_single_line = fun v =>
    std.is_string v && !(std.string.contains "\n" v) && !(std.string.contains "\r" v)
  in
  let LoopbackAddress = std.contract.from_predicate is_loopback_address in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let HttpUrl = std.contract.from_predicate is_http_url in
  let RocketLogLevel =
    std.contract.from_predicate (fun v =>
      std.is_string v && std.array.elem v ["trace", "debug", "info", "warn", "error", "critical", "off"]
    )
  in
  let forbidden_secret_env_keys = [
    "ADMIN_TOKEN",
    "DATABASE_URL",
    "DUO_SKEY",
    "PUSH_INSTALLATION_KEY",
    "SMTP_PASSWORD",
    "SSO_CLIENT_SECRET",
    "YUBICO_SECRET_KEY",
  ]
  in
  let _validate_settings_impl = fun cfg =>
    let extra_keys = std.record.fields cfg.extra_env in
    let bad_extra_keys = extra_keys |> std.array.filter (fun k => !(is_env_key k)) in
    let secret_extra_keys =
      extra_keys
      |> std.array.filter (fun k => std.array.elem k forbidden_secret_env_keys)
    in
    let multiline_extra_vals =
      cfg.extra_env
      |> std.record.values
      |> std.array.filter (fun v => !(is_single_line v))
    in
    let forbidden_extra_env_files =
      cfg.extra_environment_files
      |> std.array.filter credentials.is_forbidden_secret_path
    in
    let bad_extra_env_files =
      cfg.extra_environment_files
      |> std.array.filter (fun p => !(credentials.is_valid_secret_path p))
    in
    if !(is_loopback_address cfg.rocket_address) then
      'Error { message = "vaultwarden requires loopback-only rocket_address (127.0.0.1 or ::1), got '%{cfg.rocket_address}'" }
    else if !(is_http_url cfg.domain) then
      'Error { message = "vaultwarden domain must be an http(s) URL, got '%{cfg.domain}'" }
    else if !(is_absolute_path cfg.data_dir) then
      'Error { message = "vaultwarden data_dir must be an absolute path" }
    else if std.record.has_field "admin_token_file" cfg && credentials.is_forbidden_secret_path cfg.admin_token_file then
      'Error { message = "vaultwarden admin_token_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.record.has_field "admin_token_file" cfg && !(credentials.is_valid_secret_path cfg.admin_token_file) then
      'Error { message = "vaultwarden admin_token_file must be a valid absolute secret path" }
    else if std.array.length forbidden_extra_env_files > 0 then
      'Error { message = "vaultwarden extra_environment_files rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.array.length bad_extra_env_files > 0 then
      'Error { message = "vaultwarden extra_environment_files entries must be valid absolute secret paths" }
    else if std.array.length secret_extra_keys > 0 then
      'Error { message = "vaultwarden rejects inline secret keys in extra_env (use LoadCredential or extra_environment_files): %{std.string.join ", " secret_extra_keys}" }
    else if std.array.length bad_extra_keys > 0 then
      'Error { message = "vaultwarden extra_env keys must be UPPER_SNAKE_CASE: %{std.string.join ", " bad_extra_keys}" }
    else if std.array.length multiline_extra_vals > 0 then
      'Error { message = "vaultwarden extra_env values must be single-line strings" }
    else if cfg.rocket_port == cfg.websocket_port then
      'Error { message = "vaultwarden rocket_port and websocket_port must be distinct" }
    else
      'Ok
  in
  let bool_str = fun b => if b then "true" else "false" in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/vaultwarden",
        description = "Native OnixOS Vaultwarden password manager server (vaultwarden.service) with static vaultwarden:vaultwarden state under /var/lib/vaultwarden, loopback-only Rocket HTTP bind, and sops-decrypted LoadCredential admin token.",
        categories = ["security", "password-manager", "web"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/vaultwarden/default.nix; this module emits the native OnixOS systemd-host vaultwarden.service unit, /etc/vaultwarden/vaultwarden.env, static user/group, and hardened sandboxing.",
          },
        ],
      },
      packages = [
        "openssl",
        "vaultwarden",
        "vaultwarden-webvault",
      ],
      roles.host = {
        user
          | doc "Static system user owning data_dir and running vaultwarden.service."
          | onix.UnixName
          | default
          = "vaultwarden",
        group
          | doc "Static system group owning data_dir."
          | onix.UnixName
          | default
          = "vaultwarden",
        data_dir
          | doc "Durable Vaultwarden state directory (SQLite database, attachments, RSA keys)."
          | AbsolutePath
          | default
          = "/var/lib/vaultwarden",
        domain
          | doc "External URL serving Vaultwarden (DOMAIN env var)."
          | HttpUrl
          | default
          = "https://vault.robitzs.ch",
        rocket_address
          | doc "Loopback-only Rocket HTTP bind address (strictly 127.0.0.1 or ::1)."
          | LoopbackAddress
          | default
          = "127.0.0.1",
        rocket_port
          | doc "Rocket HTTP listener port (ROCKET_PORT)."
          | onix.Port
          | default
          = 8222,
        websocket_enabled
          | doc "Enable WebSocket live-sync notifications (WEBSOCKET_ENABLED)."
          | Bool
          | default
          = true,
        websocket_port
          | doc "WebSocket listener port (WEBSOCKET_PORT)."
          | onix.Port
          | default
          = 3012,
        signups_allowed
          | doc "Allow public user signups (SIGNUPS_ALLOWED)."
          | Bool
          | default
          = false,
        invitations_allowed
          | doc "Allow admin/organization email invitations (INVITATIONS_ALLOWED)."
          | Bool
          | default
          = true,
        show_password_hint
          | doc "Show password hints on the login screen (SHOW_PASSWORD_HINT)."
          | Bool
          | default
          = false,
        web_vault_enabled
          | doc "Serve the bundled Bitwarden web vault from vaultwarden-webvault."
          | Bool
          | default
          = true,
        rocket_log
          | doc "Rocket log verbosity level (ROCKET_LOG)."
          | RocketLogLevel
          | default
          = "warn",
        enable_admin_token
          | doc "Wire sops-decrypted admin_token via systemd LoadCredential=admin_token and ADMIN_TOKEN_FILE=%d/admin_token."
          | Bool
          | default
          = true,
        admin_token_file
          | doc "Path to the sops-decrypted admin_token secret on disk (defaults to /run/artifacts/vaultwarden-<instance>/admin_token; rejects /run/secrets/...)."
          | credentials.SecretPath
          | optional,
        extra_environment_files
          | doc "Additional systemd EnvironmentFile paths (e.g., sops-decrypted SMTP env file under /run/artifacts/...) never stored in /etc."
          | Array credentials.SecretPath
          | default
          = [],
        extra_env
          | doc "Additional non-secret UPPER_SNAKE_CASE environment variables written to /etc/vaultwarden/vaultwarden.env."
          | { _ : String }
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
      let admin_token_path =
        if std.record.has_field "admin_token_file" cfg then
          cfg.admin_token_file
        else
          "/run/artifacts/vaultwarden-%{args.instance_name}/admin_token"
      in
      let base_env =
        {
          DATA_FOLDER = cfg.data_dir,
          DOMAIN = cfg.domain,
          INVITATIONS_ALLOWED = bool_str cfg.invitations_allowed,
          ROCKET_ADDRESS = cfg.rocket_address,
          ROCKET_LOG = cfg.rocket_log,
          ROCKET_PORT = std.to_string cfg.rocket_port,
          SHOW_PASSWORD_HINT = bool_str cfg.show_password_hint,
          SIGNUPS_ALLOWED = bool_str cfg.signups_allowed,
          WEBSOCKET_ADDRESS = cfg.rocket_address,
          WEBSOCKET_ENABLED = bool_str cfg.websocket_enabled,
          WEBSOCKET_PORT = std.to_string cfg.websocket_port,
          WEB_VAULT_ENABLED = bool_str cfg.web_vault_enabled,
        }
        & (
          if cfg.web_vault_enabled then
            { WEB_VAULT_FOLDER = "%{p."vaultwarden-webvault"}/share/vaultwarden/vault" }
          else
            {}
        )
      in
      let merged_env = base_env & cfg.extra_env in
      let env_file_text =
        merged_env
        |> std.record.fields
        |> std.array.sort std.string.compare
        |> std.array.map (fun k => "%{k}=%{std.record.get k merged_env}")
        |> std.string.join "\n"
        |> (fun body => body ++ "\n")
      in
      let state_dir_opts =
        if cfg.data_dir == "/var/lib/vaultwarden" then
          {
            StateDirectory = "vaultwarden",
            StateDirectoryMode = "0700",
          }
        else
          {}
      in
      let is_socket_mode = cfg.credentials_mode == 'socket in
      let extra_env_bindings =
        cfg.extra_environment_files
        |> std.array.map_with_index (fun idx env_path =>
          if is_socket_mode && credentials.is_artifact_path env_path then
            credentials.bind_env_credential cfg.credentials_mode cfg.credentials_socket "extra-env-%{std.to_string idx}" env_path
          else
            { kind = 'env_file, directive = env_path }
        )
      in
      let extra_env_files_effective =
        extra_env_bindings
        |> std.array.filter (fun b => b.kind == 'env_file)
        |> std.array.map (fun b => b.directive)
      in
      let extra_env_creds =
        extra_env_bindings
        |> std.array.filter (fun b => b.kind == 'load_credential)
        |> std.array.map (fun b => b.directive)
      in
      let admin_cred_list =
        if cfg.enable_admin_token then
          [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "admin_token" admin_token_path).directive]
        else
          []
      in
      let all_load_credentials = admin_cred_list @ extra_env_creds in
      let credential_opts =
        (if std.array.length all_load_credentials > 0 then { LoadCredential = all_load_credentials } else {})
        & (
          if cfg.enable_admin_token then
            {
              Environment = [
                "PATH=%{p.openssl}/bin:/run/current-system/sw/bin",
                "ADMIN_TOKEN_FILE=%d/admin_token",
              ],
            }
          else
            {
              Environment = ["PATH=%{p.openssl}/bin:/run/current-system/sw/bin"],
            }
        )
      in
      let unit_ordering =
        credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"]
      in
      let artifact_specs =
        (if cfg.enable_admin_token then [{ path = admin_token_path, secret = true }] else [])
        @ (cfg.extra_environment_files |> std.array.map (fun env_path => { path = env_path, secret = true }))
      in
      {
        output =
          {
            host = {
              packages = [p.vaultwarden],
              users."%{cfg.user}" = {
                group = cfg.group,
                home = cfg.data_dir,
                description = "Vaultwarden password manager",
              },
              groups."%{cfg.group}" = {},
              tmpfiles = [
                "d %{cfg.data_dir} 0700 %{cfg.user} %{cfg.group} -",
              ],
              files."vaultwarden/vaultwarden.env" = {
                text = env_file_text,
                mode = "0640",
                user = "root",
                group = cfg.group,
              },
              units."vaultwarden.service" = {
                sections = {
                  Unit =
                    {
                      Description = "Vaultwarden password manager server",
                      X-Restart-Triggers = std.hash 'Sha256 env_file_text,
                    }
                    & unit_ordering,
                  Service =
                    {
                      Type = "simple",
                      User = cfg.user,
                      Group = cfg.group,
                      WorkingDirectory = cfg.data_dir,
                      EnvironmentFile = ["/etc/vaultwarden/vaultwarden.env"] @ extra_env_files_effective,
                      ExecStart = "%{p.vaultwarden}/bin/vaultwarden",
                      LimitNOFILE = "1048576",
                      CapabilityBoundingSet = "",
                      DeviceAllow = "",
                      DevicePolicy = "closed",
                      LockPersonality = "true",
                      MemoryDenyWriteExecute = "true",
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
                      ProtectProc = "noaccess",
                      ProtectSystem = "strict",
                      ReadWritePaths = [cfg.data_dir],
                      RemoveIPC = "true",
                      RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
                      RestrictNamespaces = "true",
                      RestrictRealtime = "true",
                      RestrictSUIDSGID = "true",
                      SystemCallArchitectures = "native",
                      SystemCallFilter = ["@system-service", "~@privileged"],
                      Restart = "always",
                      RestartSec = "5",
                      UMask = "0077",
                    }
                    & state_dir_opts
                    & credential_opts,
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
        openssl = "/nix/store/00000000000000000000000000000000-openssl",
        vaultwarden = "/nix/store/00000000000000000000000000000000-vaultwarden",
        "vaultwarden-webvault" = "/nix/store/00000000000000000000000000000000-vaultwarden-webvault",
      }
      in
      let run_output = fun instance overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "vaultwarden",
              role_name = 'host,
              instance_name = instance,
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let aspen1_out = run_output "brittonr-vault" {} in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let unit = aspen1.units."vaultwarden.service" in
      let env_text = aspen1.files."vaultwarden/vaultwarden.env".text in
      let custom_out =
        run_output
          "custom-vault"
          {
            domain | force = "https://vault.example.com",
            signups_allowed | force = true,
            web_vault_enabled | force = false,
            admin_token_file = "/run/artifacts/vaultwarden-custom/admin_token",
            extra_environment_files = ["/run/artifacts/vaultwarden-smtp/smtp.env"],
            extra_env = { LOG_LEVEL = "info" },
          }
      in
      let custom = custom_out.host | onix.host.HostOutput in
      let no_admin_out = run_output "brittonr-vault" { enable_admin_token | force = false } in
      let no_admin = no_admin_out.host | onix.host.HostOutput in
      let plain_cfg = {
        user = "vaultwarden",
        group = "vaultwarden",
        data_dir = "/var/lib/vaultwarden",
        domain = "https://vault.robitzs.ch",
        rocket_address = "127.0.0.1",
        rocket_port = 8222,
        websocket_enabled = true,
        websocket_port = 3012,
        signups_allowed = false,
        invitations_allowed = true,
        show_password_hint = false,
        web_vault_enabled = true,
        rocket_log = "warn",
        enable_admin_token = true,
        extra_environment_files = [],
        extra_env = {},
      }
      in
      [
        # Positive: static user/group & durable state preservation
        aspen1.users.vaultwarden.group == "vaultwarden",
        aspen1.users.vaultwarden.home == "/var/lib/vaultwarden",
        std.record.has_field "vaultwarden" aspen1.groups,
        aspen1.tmpfiles == ["d /var/lib/vaultwarden 0700 vaultwarden vaultwarden -"],

        # Positive: unit & loopback-only Rocket HTTP bind + LoadCredential secret wiring
        unit.wanted_by == ["multi-user.target"],
        unit.sections.Service.User == "vaultwarden",
        unit.sections.Service.Group == "vaultwarden",
        unit.sections.Service.StateDirectory == "vaultwarden",
        unit.sections.Service.ExecStart == "/nix/store/00000000000000000000000000000000-vaultwarden/bin/vaultwarden",
        unit.sections.Service.EnvironmentFile == ["/etc/vaultwarden/vaultwarden.env"],
        unit.sections.Service.LoadCredential == ["admin_token:/run/artifacts/vaultwarden-brittonr-vault/admin_token"],
        aspen1_out.artifacts."vaultwarden-brittonr-vault".files.admin_token.secret,
        std.array.elem "ADMIN_TOKEN_FILE=%d/admin_token" unit.sections.Service.Environment,
        unit.sections.Service.ProtectSystem == "strict",
        unit.sections.Service.NoNewPrivileges == "true",
        unit.sections.Service.MemoryDenyWriteExecute == "true",
        unit.sections.Service.ReadWritePaths == ["/var/lib/vaultwarden"],

        # Positive: env file contents (never inline ADMIN_TOKEN)
        std.string.contains "DATA_FOLDER=/var/lib/vaultwarden\n" env_text,
        std.string.contains "DOMAIN=https://vault.robitzs.ch\n" env_text,
        std.string.contains "ROCKET_ADDRESS=127.0.0.1\n" env_text,
        std.string.contains "ROCKET_PORT=8222\n" env_text,
        std.string.contains "SIGNUPS_ALLOWED=false\n" env_text,
        std.string.contains "WEB_VAULT_FOLDER=/nix/store/00000000000000000000000000000000-vaultwarden-webvault/share/vaultwarden/vault\n" env_text,
        !(std.string.contains "ADMIN_TOKEN=" env_text),
        aspen1.firewall.allowed_tcp_ports == [],
        aspen1.firewall.allowed_udp_ports == [],

        # Positive: custom overrides & disabled admin token
        credentials.assert_no_dangling_credentials aspen1_out,
        credentials.assert_no_dangling_credentials custom_out,
        credentials.assert_no_dangling_credentials no_admin_out,
        custom.units."vaultwarden.service".sections.Service.LoadCredential == ["admin_token:/run/artifacts/vaultwarden-custom/admin_token"],
        custom.units."vaultwarden.service".sections.Service.EnvironmentFile == ["/etc/vaultwarden/vaultwarden.env", "/run/artifacts/vaultwarden-smtp/smtp.env"],
        std.string.contains "SIGNUPS_ALLOWED=true\n" custom.files."vaultwarden/vaultwarden.env".text,
        std.string.contains "LOG_LEVEL=info\n" custom.files."vaultwarden/vaultwarden.env".text,
        !(std.string.contains "WEB_VAULT_FOLDER=" custom.files."vaultwarden/vaultwarden.env".text),
        !(std.record.has_field "LoadCredential" no_admin.units."vaultwarden.service".sections.Service),

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { admin_token_file = "/run/secrets/vars/vaultwarden/admin_token" }))
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { extra_environment_files | force = ["/run/secrets/vaultwarden/smtp.env"] }))
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { rocket_address | force = "0.0.0.0" }))
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { rocket_address | force = "192.168.1.239" }))
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { extra_env | force = { ADMIN_TOKEN = "leaked-secret" } }))
          "inline secret keys",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { domain | force = "vault.robitzs.ch" }))
          "http(s) URL",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { data_dir | force = "relative/vaultwarden" }))
          "absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { websocket_port | force = 8222 }))
          "must be distinct",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
