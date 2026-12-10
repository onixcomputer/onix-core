# Native OnixOS SearXNG metasearch service (`searxng.service`) + optional
# Tailscale HTTPS reverse proxy (`searxng-serve.service`).
#
# Emits:
# - Static `searx:searx` system user/group
# - `/etc/searxng/settings.yml` (template with `$SEARX_SECRET_KEY` and optional
#   Kagi / developer / Tidal engine blocks) and `/etc/searxng/limiter.toml`
# - Pure Nushell `/etc/searxng/searxng-init.nu` renderer substituting secrets
#   from `EnvironmentFile` into `/run/searx/settings.yml` (`0600`) at service start
#   (zero POSIX shell / Python wrapper scripts)
# - `searxng.service` bound to loopback HTTP (`127.0.0.1:8888`)
# - Optional `searxng-serve.service` publishing the private Tailscale HTTPS
#   endpoint (`tailscale serve --bg --https=443 --set-path=/ http://127.0.0.1:8888`)
#
# Parity target: modules/searxng/ + machines/aspen1/searxng-serve.nix.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_loopback = fun addr =>
    addr == "127.0.0.1" || addr == "::1"
  in
  let is_bind_addr = fun addr =>
    std.is_string addr && std.string.is_match "^[A-Za-z0-9:.%_-]+$" addr
  in
  let is_http_url = fun u =>
    std.is_string u && std.string.is_match "^https?://[^\\s]+$" u
  in
  let is_tailscale_login = fun login =>
    std.is_string login && std.string.is_match "^[^@\\s,]+@[^@\\s,]+$" login
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let BindAddress = std.contract.from_predicate is_bind_addr in
  let HttpUrl = std.contract.from_predicate is_http_url in
  let TailscaleLogin = std.contract.from_predicate is_tailscale_login in
  let forbidden_secret_fields = [
    "secret_key",
    "kagi_session_token",
    "kagi_engine_token",
    "tidal_session_token",
    "tidal_engine_token",
  ]
  in
  let developer_engines = [
    {
      name = "github",
      engine = "github",
      shortcut = "gh",
      disabled = false,
    },
    {
      name = "nixos options",
      engine = "nix_options",
      option_source = "nixos",
      shortcut = "nixopts",
      categories = ["it", "software wikis"],
      timeout = 10,
      disabled = false,
    },
    {
      name = "home manager",
      engine = "nix_options",
      option_source = "home_manager",
      shortcut = "hm",
      categories = ["it", "software wikis"],
      timeout = 10,
      disabled = false,
    },
    {
      name = "noogle",
      engine = "noogle_catalog",
      shortcut = "noogle",
      categories = ["it", "software wikis"],
      disabled = false,
    },
  ]
  in
  let _validate_settings_impl = fun cfg _machine_name =>
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let bad_logins =
      cfg.kagi_tailscale_logins
      |> std.array.filter (fun l => !(is_tailscale_login l))
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "searxng rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_bind_addr cfg.bind_address) then
      'Error { message = "searxng bind_address must be a non-empty address without whitespace or URL syntax" }
    else if cfg.serve_enable && cfg.bind_address != "127.0.0.1" then
      'Error { message = "searxng-serve Tailscale proxy requires loopback bind_address 127.0.0.1" }
    else if cfg.serve_enable && cfg.open_firewall then
      'Error { message = "searxng-serve Tailscale proxy forbids opening the backend firewall port" }
    else if !cfg.enable_kagi && cfg.kagi_default then
      'Error { message = "searxng kagi_default requires enable_kagi = true" }
    else if !cfg.enable_kagi && std.array.length cfg.kagi_tailscale_logins > 0 then
      'Error { message = "searxng kagi_tailscale_logins requires enable_kagi = true" }
    else if std.array.length bad_logins > 0 then
      'Error { message = "searxng kagi_tailscale_logins must contain bare login addresses without spaces or commas" }
    else if std.array.length cfg.kagi_tailscale_logins > 0 && !(is_loopback cfg.bind_address) then
      'Error { message = "searxng kagi_tailscale_logins requires a loopback bind_address" }
    else if cfg.kagi_timeout_seconds <= 0 || cfg.kagi_timeout_seconds > 30 then
      'Error { message = "searxng kagi_timeout_seconds must be between 1 and 30" }
    else if std.record.has_field "base_url" cfg && !(is_http_url cfg.base_url) then
      'Error { message = "searxng base_url must be an http:// or https:// URL" }
    else if cfg.open_firewall && (!(std.record.has_field "firewall_interface" cfg) || cfg.firewall_interface == "" || cfg.firewall_interface == "lo") then
      'Error { message = "searxng requires a non-loopback firewall_interface when open_firewall is true" }
    else if credentials.is_forbidden_secret_path cfg.secret_env_file then
      'Error { message = "searxng secret_env_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if !(credentials.is_valid_secret_path cfg.secret_env_file) then
      'Error { message = "searxng secret_env_file must be a valid absolute secret path" }
    else if std.record.has_field "kagi_env_file" cfg && credentials.is_forbidden_secret_path cfg.kagi_env_file then
      'Error { message = "searxng kagi_env_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.record.has_field "kagi_env_file" cfg && !(credentials.is_valid_secret_path cfg.kagi_env_file) then
      'Error { message = "searxng kagi_env_file must be a valid absolute secret path" }
    else if std.record.has_field "tidal_env_file" cfg && credentials.is_forbidden_secret_path cfg.tidal_env_file then
      'Error { message = "searxng tidal_env_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.record.has_field "tidal_env_file" cfg && !(credentials.is_valid_secret_path cfg.tidal_env_file) then
      'Error { message = "searxng tidal_env_file must be a valid absolute secret path" }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/searxng",
        description = "Native OnixOS loopback SearXNG metasearch engine (searxng.service) with pure-Nushell secret rendering, optional Kagi/Developer/Tidal engines, and optional Tailscale HTTPS reverse proxy (searxng-serve.service).",
        categories = ["search", "web", "searxng"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/searxng + machines/aspen1/searxng-serve.nix; this module emits native OnixOS systemd-host searxng.service, optional searxng-serve.service, /etc/searxng/settings.yml, and pure-Nushell secret rendering.",
          },
        ],
      },
      packages = [
        "coreutils",
        "nushell",
        "searxng",
        "tailscale",
      ],
      roles.host = {
        user
          | doc "Static system user running searxng.service."
          | onix.UnixName
          | default
          = "searx",
        group
          | doc "Static primary group for searxng.service."
          | onix.UnixName
          | default
          = "searx",
        bind_address
          | doc "HTTP listener bind address (loopback 127.0.0.1 by default)."
          | BindAddress
          | default
          = "127.0.0.1",
        port
          | doc "HTTP listener port."
          | onix.Port
          | default
          = 8888,
        base_url
          | doc "Optional external HTTP/HTTPS URL advertised by SearXNG (e.g. https://aspen1.bison-tailor.ts.net/)."
          | HttpUrl
          | optional,
        instance_name
          | doc "Display name shown in the SearXNG UI."
          | onix.NonEmptyString
          | default
          = "Onix Search",
        enable_json
          | doc "Enable JSON search format alongside HTML for API/agent clients."
          | Bool
          | default
          = true,
        limiter
          | doc "Enable SearXNG limiter settings (with loopback trusted_proxies)."
          | Bool
          | default
          = false,
        trusted_proxies
          | doc "Trusted reverse proxy CIDRs written to /etc/searxng/limiter.toml."
          | Array onix.NonEmptyString
          | default
          = ["127.0.0.1/32", "::1/128"],
        secret_env_file
          | doc "Runtime EnvironmentFile providing SEARX_SECRET_KEY (sops-decrypted path; rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | default
          = "/run/artifacts/searxng-searxng-aspen1/env-file",
        enable_developer_engines
          | doc "Enable GitHub, NixOS options, Home Manager options, and Noogle engines."
          | Bool
          | default
          = true,
        enable_kagi
          | doc "Enable the private Kagi session engine (requires kagi_env_file at runtime)."
          | Bool
          | default
          = false,
        kagi_default
          | doc "Enable Kagi by default for ordinary general searches."
          | Bool
          | default
          = false,
        kagi_timeout_seconds
          | doc "Maximum duration of a Kagi request in seconds (1..=30)."
          | onix.PositiveInteger
          | default
          = 10,
        kagi_tailscale_logins
          | doc "Tailscale logins permitted to use Kagi without an engine token via local Tailscale Serve."
          | Array TailscaleLogin
          | default
          = [],
        kagi_env_file
          | doc "Optional runtime EnvironmentFile providing KAGI_SESSION_TOKEN and KAGI_ENGINE_TOKEN (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | optional,
        enable_tidal
          | doc "Enable private Tidal catalog + YouTube engines (requires tidal_env_file at runtime)."
          | Bool
          | default
          = false,
        tidal_env_file
          | doc "Optional runtime EnvironmentFile providing TIDAL_SESSION_TOKEN and TIDAL_ENGINE_TOKEN (rejects raw /run/secrets/...)."
          | credentials.SecretPath
          | optional,
        serve_enable
          | doc "Emit searxng-serve.service to publish the loopback listener via Tailscale Serve HTTPS."
          | Bool
          | default
          = true,
        serve_https_port
          | doc "Tailscale Serve HTTPS port (default 443)."
          | onix.Port
          | default
          = 443,
        serve_path
          | doc "URL path prefix published by searxng-serve.service."
          | onix.NonEmptyString
          | default
          = "/",
        open_firewall
          | doc "Open TCP port on firewall_interface (forbidden when serve_enable is true)."
          | Bool
          | default
          = false,
        firewall_interface
          | doc "Interface used when open_firewall is true."
          | onix.NonEmptyString
          | optional,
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
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let custom_engines = cfg.enable_kagi || cfg.enable_developer_engines || cfg.enable_tidal in
      let kagi_engines =
        if cfg.enable_kagi then
          [
            {
              name = "kagi-private",
              engine = "kagi_session",
              shortcut = "kg",
              categories = ["general", "web"],
              disabled = !cfg.kagi_default,
              timeout = cfg.kagi_timeout_seconds,
              session_token = "$KAGI_SESSION_TOKEN",
              tokens = ["$KAGI_ENGINE_TOKEN"],
            },
          ]
        else
          []
      in
      let dev_engines = if cfg.enable_developer_engines then developer_engines else [] in
      let tidal_engines =
        if cfg.enable_tidal then
          [
            {
              name = "tidal",
              engine = "tidal_catalog",
              shortcut = "tidal",
              categories = ["music"],
              disabled = false,
              timeout = 10,
              session_token = "$TIDAL_SESSION_TOKEN",
              tokens = [if cfg.enable_kagi then "$KAGI_ENGINE_TOKEN" else "$TIDAL_ENGINE_TOKEN"],
            },
            {
              name = "youtube",
              engine = "youtube_noapi",
              shortcut = "yt",
              disabled = false,
            },
          ]
        else
          []
      in
      let server_section =
        {
          bind_address = cfg.bind_address,
          port = cfg.port,
          limiter = cfg.limiter,
          secret_key = "$SEARX_SECRET_KEY",
        }
        & (if std.record.has_field "base_url" cfg then { base_url = cfg.base_url } else {})
      in
      let settings_record =
        {
          use_default_settings = true,
          general = {
            debug = false,
            instance_name = cfg.instance_name,
          },
          server = server_section,
          search = {
            formats = ["html"] @ (if cfg.enable_json then ["json"] else []),
          },
        }
        & (
          if custom_engines then
            { engines = kagi_engines @ dev_engines @ tidal_engines }
          else
            {}
        )
      in
      let settings_yml = std.serialize 'Yaml settings_record in
      let limiter_toml =
        std.serialize 'Toml {
          botdetection = {
            trusted_proxies = cfg.trusted_proxies,
          },
        }
      in
      let init_script =
        m%"
          #!%{p.nushell}/bin/nu
          # Render /etc/searxng/settings.yml into /run/searx/settings.yml with
          # runtime secret placeholders substituted from EnvironmentFile or
          # systemd LoadCredential= ($CREDENTIALS_DIRECTORY/{searx-env,kagi-env,tidal-env}).
          let run_dir = "/run/searx"
          let tmpl = (open --raw "/etc/searxng/settings.yml")
          mut cred_vars = {}
          let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
          if ($cred_dir | is-not-empty) {
            for cred_name in ["searx-env", "kagi-env", "tidal-env"] {
              let cred_path = ($cred_dir | path join $cred_name)
              if ($cred_path | path exists) {
                for raw_line in (open --raw $cred_path | lines) {
                  let line = ($raw_line | str trim)
                  if ($line | is-not-empty) and (not ($line | str starts-with "#")) and ($line | str contains "=") {
                    let parts = ($line | split row --number 2 "=")
                    let k = ($parts | get 0 | str trim)
                    let v = ($parts | get 1 | str trim | str trim --char '"' | str trim --char "'")
                    $cred_vars = ($cred_vars | upsert $k $v)
                  }
                }
              }
            }
          }
          let secret_key = ($cred_vars | get -o SEARX_SECRET_KEY | default ($env.SEARX_SECRET_KEY? | default ""))
          if ($secret_key | is-empty) {
            print -e "searxng: SEARX_SECRET_KEY is empty or missing from EnvironmentFile or CREDENTIALS_DIRECTORY"
            exit 1
          }
          mut rendered = ($tmpl | str replace --all "$SEARX_SECRET_KEY" $secret_key)
          for var_name in ["KAGI_SESSION_TOKEN", "KAGI_ENGINE_TOKEN", "TIDAL_SESSION_TOKEN", "TIDAL_ENGINE_TOKEN"] {
            let val = ($cred_vars | get -o $var_name | default ($env | get -o $var_name | default ""))
            if ($val | is-not-empty) {
              $rendered = ($rendered | str replace --all $"$($var_name)" $val)
            }
          }
          mkdir $run_dir
          let out_settings = ($run_dir | path join "settings.yml")
          $rendered | save --force $out_settings
          ^%{p.coreutils}/bin/chmod 0600 $out_settings
          ^%{p.coreutils}/bin/ln -sfn "/etc/searxng/limiter.toml" ($run_dir | path join "limiter.toml")
        "%
      in
      let env_bindings =
        [credentials.bind_env_credential cfg.credentials_mode cfg.credentials_socket "searx-env" cfg.secret_env_file]
        @ (
          if cfg.enable_kagi && std.record.has_field "kagi_env_file" cfg then
            [credentials.bind_env_credential cfg.credentials_mode cfg.credentials_socket "kagi-env" cfg.kagi_env_file]
          else
            []
        )
        @ (
          if cfg.enable_tidal && std.record.has_field "tidal_env_file" cfg then
            [credentials.bind_env_credential cfg.credentials_mode cfg.credentials_socket "tidal-env" cfg.tidal_env_file]
          else
            []
        )
      in
      let env_files =
        [cfg.secret_env_file]
        @ (
          if cfg.enable_kagi && std.record.has_field "kagi_env_file" cfg then
            [cfg.kagi_env_file]
          else
            []
        )
        @ (
          if cfg.enable_tidal && std.record.has_field "tidal_env_file" cfg then
            [cfg.tidal_env_file]
          else
            []
        )
      in
      let effective_env_files =
        env_bindings
        |> std.array.filter (fun b => b.kind == 'env_file)
        |> std.array.map (fun b => b.directive)
      in
      let socket_load_credentials =
        env_bindings
        |> std.array.filter (fun b => b.kind == 'load_credential)
        |> std.array.map (fun b => b.directive)
      in
      let secret_service_opts =
        (if std.array.length effective_env_files > 0 then { EnvironmentFile = effective_env_files } else {})
        & (if std.array.length socket_load_credentials > 0 then { LoadCredential = socket_load_credentials } else {})
      in
      let searx_env =
        ["SEARXNG_SETTINGS_PATH=/run/searx"]
        @ (
          if std.array.length cfg.kagi_tailscale_logins > 0 then
            ["KAGI_TAILSCALE_LOGINS=%{std.string.join "," cfg.kagi_tailscale_logins}"]
          else
            []
        )
      in
      let searxng_unit = {
        "searxng.service" = {
          sections = {
            Unit =
              {
                Description = "SearXNG loopback metasearch server (%{cfg.instance_name})",
              }
              & credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"],
            Service =
              {
                Type = "simple",
                User = cfg.user,
                Group = cfg.group,
                RuntimeDirectory = "searx",
                RuntimeDirectoryMode = "0750",
                CacheDirectory = "searx",
                CacheDirectoryMode = "0700",
                Environment = searx_env,
                ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/searxng/searxng-init.nu",
                ExecStart = "%{p.searxng}/bin/searxng-run",
                Restart = "on-failure",
                RestartSec = "5",
                UMask = "0077",
                CapabilityBoundingSet = "",
                NoNewPrivileges = "true",
                PrivateDevices = "true",
                PrivateTmp = "true",
                ProtectClock = "true",
                ProtectControlGroups = "true",
                ProtectHome = "true",
                ProtectHostname = "true",
                ProtectKernelLogs = "true",
                ProtectKernelModules = "true",
                ProtectKernelTunables = "true",
                ProtectSystem = "strict",
                LockPersonality = "true",
                RemoveIPC = "true",
                RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
                RestrictNamespaces = "true",
                RestrictRealtime = "true",
                RestrictSUIDSGID = "true",
                SystemCallArchitectures = "native",
              }
              & secret_service_opts,
          },
          wanted_by = ["multi-user.target"],
        },
      }
      in
      let serve_unit =
        if cfg.serve_enable then
          {
            "searxng-serve.service" = {
              sections = {
                Unit = {
                  Description = "Private SearXNG Tailscale HTTPS endpoint",
                  After = ["tailscaled.service", "network-online.target", "searxng.service"],
                  Wants = ["tailscaled.service", "network-online.target", "searxng.service"],
                  StartLimitIntervalSec = "1200",
                  StartLimitBurst = "30",
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "yes",
                  ExecStart = "%{p.tailscale}/bin/tailscale serve --bg --https=%{std.to_string cfg.serve_https_port} --set-path=%{cfg.serve_path} http://%{cfg.bind_address}:%{std.to_string cfg.port}",
                  Restart = "on-failure",
                  RestartSec = "10s",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let firewall_out =
        if cfg.open_firewall then
          {
            interfaces."%{cfg.firewall_interface}" = {
              allowed_tcp_ports = [cfg.port],
              allowed_udp_ports = [],
            },
          }
        else
          {}
      in
      let artifact_specs =
        env_files |> std.array.map (fun env_path => { path = env_path, secret = true })
      in
      {
        output =
          {
            host = {
              packages =
                [p.searxng, p.nushell]
                @ (if cfg.serve_enable then [p.tailscale] else []),
              users."%{cfg.user}" = {
                group = cfg.group,
                description = "SearXNG metasearch daemon",
              },
              groups."%{cfg.group}" = {},
              files = {
                "searxng/settings.yml".text = settings_yml,
                "searxng/limiter.toml".text = limiter_toml,
                "searxng/searxng-init.nu" = {
                  text = init_script,
                  mode = "0755",
                },
              },
              units = searxng_unit & serve_unit,
              firewall = firewall_out,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        searxng = "/nix/store/00000000000000000000000000000000-searxng",
        tailscale = "/nix/store/00000000000000000000000000000000-tailscale",
      }
      in
      let run_output = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "searxng",
              role_name = 'host,
              instance_name = "searxng-aspen1",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let run = fun overrides => (run_output overrides).host | onix.host.HostOutput in
      let aspen1_out = run_output {
        base_url = "https://aspen1.bison-tailor.ts.net/",
        enable_kagi | force = true,
        kagi_default | force = true,
        kagi_tailscale_logins | force = ["brittonrobitzsch@gmail.com"],
        kagi_env_file = "/run/artifacts/searxng-searxng-aspen1-kagi/env-file",
        enable_tidal | force = true,
        tidal_env_file = "/run/artifacts/searxng-searxng-aspen1-tidal/env-file",
      }
      in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let no_serve = run { serve_enable | force = false } in
      let settings_yml = aspen1.files."searxng/settings.yml".text in
      let limiter_toml = aspen1.files."searxng/limiter.toml".text in
      let init_nu = aspen1.files."searxng/searxng-init.nu".text in
      let unit = aspen1.units."searxng.service" in
      let serve_unit = aspen1.units."searxng-serve.service" in
      let plain_cfg = {
        user = "searx",
        group = "searx",
        bind_address = "127.0.0.1",
        port = 8888,
        instance_name = "Onix Search",
        enable_json = true,
        limiter = false,
        trusted_proxies = ["127.0.0.1/32", "::1/128"],
        secret_env_file = "/run/artifacts/searxng-searxng-aspen1/env-file",
        enable_developer_engines = true,
        enable_kagi = false,
        kagi_default = false,
        kagi_timeout_seconds = 10,
        kagi_tailscale_logins = [],
        enable_tidal = false,
        serve_enable = true,
        serve_https_port = 443,
        serve_path = "/",
        open_firewall = false,
      }
      in
      [
        # Positive: searxng.service + settings.yml + limiter.toml + env files
        aspen1.users.searx.group == "searx",
        unit.wanted_by == ["multi-user.target"],
        unit.sections.Service.User == "searx",
        unit.sections.Service.ExecStart == "/nix/store/00000000000000000000000000000000-searxng/bin/searxng-run",
        unit.sections.Service.EnvironmentFile
        == [
          "/run/artifacts/searxng-searxng-aspen1/env-file",
          "/run/artifacts/searxng-searxng-aspen1-kagi/env-file",
          "/run/artifacts/searxng-searxng-aspen1-tidal/env-file",
        ],
        aspen1_out.artifacts."searxng-searxng-aspen1".files."env-file".secret,
        aspen1_out.artifacts."searxng-searxng-aspen1-kagi".files."env-file".secret,
        aspen1_out.artifacts."searxng-searxng-aspen1-tidal".files."env-file".secret,
        credentials.assert_no_dangling_credentials aspen1_out,
        std.array.elem "SEARXNG_SETTINGS_PATH=/run/searx" unit.sections.Service.Environment,
        std.array.elem "KAGI_TAILSCALE_LOGINS=brittonrobitzsch@gmail.com" unit.sections.Service.Environment,
        std.string.contains "bind_address: 127.0.0.1" settings_yml,
        std.string.contains "port: 8888" settings_yml,
        std.string.contains "secret_key: $SEARX_SECRET_KEY" settings_yml,
        std.string.contains "kagi-private" settings_yml,
        std.string.contains "tidal_catalog" settings_yml,
        std.string.contains "noogle_catalog" settings_yml,
        std.string.contains "127.0.0.1/32" limiter_toml,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" init_nu,
        !(std.string.contains "/bin/sh" init_nu),
        !(std.string.contains "/bin/bash" init_nu),

        # Positive: searxng-serve.service reverse proxy
        serve_unit.wanted_by == ["multi-user.target"],
        std.string.contains "tailscale serve --bg --https=443 --set-path=/ http://127.0.0.1:8888" serve_unit.sections.Service.ExecStart,
        aspen1.firewall.allowed_tcp_ports == [],
        !(std.record.has_field "searxng-serve.service" no_serve.units),

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { secret_key = "inline-secret" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bind_address | force = "0.0.0.0" }) "aspen1")
          "requires loopback bind_address",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { open_firewall | force = true, firewall_interface = "enp191s0" }) "aspen1")
          "forbids opening the backend firewall port",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { kagi_default | force = true }) "aspen1")
          "requires enable_kagi",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { enable_kagi | force = true, kagi_timeout_seconds | force = 90 }) "aspen1")
          "between 1 and 30",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { base_url = "ftp://bad.example" }) "aspen1")
          "http:// or https://",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { secret_env_file | force = "/run/secrets/vars/searxng/env-file" }) "aspen1")
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
