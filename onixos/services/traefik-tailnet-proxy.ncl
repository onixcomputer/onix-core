# Native Zero-Nix OnixOS `systemd-host` Traefik Tailnet Proxy, Static Server,
# Radicle CI Reports Router (`ci.onix.computer/reports`), Private Cloudflare
# DNS Sync, and `collie-serve` Tailscale Serve Publisher.
#
# Parity target:
#   - modules/tailscale-traefik/default.nix
#   - modules/static-server/default.nix
#   - machines/britton-desktop/tailnet-proxy.nix (`collie-serve`)
#   - machines/britton-desktop/configuration.nix (`radicle-ci-reports` + `ci.onix.computer/reports`)
#
# File-provider composition:
#   Traefik loads `/etc/traefik/static.yaml` and watches `/etc/traefik/dynamic`,
#   so `traefik-tailnet-proxy.ncl` (`tailnet-proxy.yaml`) and `kiln-factory.ncl`
#   (`kiln-factory.yaml`) compose with ZERO file merge conflicts.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r]*$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_safe_hostname = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$" v
  in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[ \\t\\r\\n'\"].*" v)
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SafeHostname = std.contract.from_predicate is_safe_hostname in
  let SafeToken = std.contract.from_predicate is_safe_token in

  let ProxyServiceSpec = {
    port | onix.Port,
    subdomain | String | default = "",
    middlewares | Array SafeToken | default = [],
    pass_host_header | Bool | default = true,
    public | Bool | default = false,
  }
  in
  let StaticServerSpec = {
    directory | AbsolutePath,
    port | onix.Port,
    host | SafeToken | default = "127.0.0.1",
    open_firewall | Bool | default = false,
    directory_listing | Bool | default = false,
  }
  in

  let default_services = {
    homepage = {
      port = 8082,
      subdomain = "home",
      middlewares = [],
      pass_host_header = false,
      public = false,
    },
  }
  in

  let _validate_settings_impl = fun cfg =>
    if !(is_safe_hostname cfg.domain) then
      'Error { message = "traefik-tailnet-proxy: domain must be a valid DNS hostname" }
    else if !(is_safe_hostname cfg.tailnet_hostname) then
      'Error { message = "traefik-tailnet-proxy: tailnet_hostname must be a valid DNS hostname" }
    else if !(std.is_string cfg.acme_email && std.string.contains "@" cfg.acme_email) then
      'Error { message = "traefik-tailnet-proxy: acme_email must be a valid email address" }
    else if std.array.length cfg.dns_resolvers == 0 then
      'Error { message = "traefik-tailnet-proxy: dns_resolvers must be non-empty" }
    else if cfg.proxy_http_port == cfg.proxy_https_port then
      'Error { message = "traefik-tailnet-proxy: proxy_http_port and proxy_https_port must be distinct" }
    else if cfg.reports_enable && !(std.string.is_match "^/" cfg.reports_url_prefix) then
      'Error { message = "traefik-tailnet-proxy: reports_url_prefix must start with '/'" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/traefik-tailnet-proxy",
        description = "Zero-Nix native OnixOS Traefik reverse proxy (Tailscale Serve ProxyProtocol v2 front door, Cloudflare ACME DNS-01, ci.onix.computer/reports static backend, optional static-server instances, private Cloudflare DNS sync, and collie-serve).",
        categories = ["networking", "web", "proxy", "tailscale"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host units (traefik, collie-serve, radicle-ci-reports, static-server, ddclient-private), pure Nushell helpers, and Traefik static/dynamic YAML configs.",
          },
        ],
      },
      packages = [
        "coreutils",
        "curl",
        "dnsutils",
        "nushell",
        "static-web-server",
        "tailscale",
        "traefik",
      ],
      roles.host =
        {
          domain
            | doc "Base domain served by Traefik (e.g. onix.computer)."
            | SafeHostname
            | default
            = "onix.computer",
          acme_email
            | doc "ACME registration email for Let's Encrypt DNS-01 certificates."
            | onix.NonEmptyString
            | default
            = "admin@onix.computer",
          tailnet_hostname
            | doc "MagicDNS hostname of this machine for Tailscale Serve passthrough."
            | SafeHostname
            | default
            = "britton-desktop.bison-tailor.ts.net",
          proxy_http_port
            | doc "Loopback HTTP port receiving ProxyProtocol v2 traffic from Tailscale Serve."
            | onix.Port
            | default
            = 18080,
          proxy_https_port
            | doc "Loopback HTTPS port receiving ProxyProtocol v2 traffic from Tailscale Serve."
            | onix.Port
            | default
            = 18443,
          serve_https_port
            | doc "Tailscale Serve MagicDNS HTTPS backend port."
            | onix.Port
            | default
            = 8443,
          collie_bridge_port
            | doc "Loopback HTTP bridge port fronted at / on MagicDNS Serve."
            | onix.Port
            | default
            = 8787,
          wiki_public_path
            | doc "Static directory served at /wiki/ on MagicDNS Tailscale Serve."
            | AbsolutePath
            | default
            = "/home/brittonr/.local/state/onix-wiki/tailscale/public",
          tailscale_api_socket
            | doc "Unix domain socket for tailscaled LocalAPI serve-config updates."
            | AbsolutePath
            | default
            = "/run/tailscale/tailscaled.sock",
          services
            | doc "Map of backend HTTP services routed by Traefik under <subdomain>.<domain>."
            | { _ : ProxyServiceSpec }
            | default
            = default_services,
          additional_subdomains
            | doc "Extra private subdomains registered in Cloudflare DNS (e.g. ci)."
            | Array SafeToken
            | default
            = ["ci"],
          traefik_dashboard
            | doc "Expose Traefik internal dashboard on traefik.<domain>."
            | Bool
            | default
            = true,
          security_headers
            | doc "Emit the security-headers Traefik HTTP middleware."
            | Bool
            | default
            = true,
          dns_resolvers
            | doc "DNS resolvers used for Traefik ACME DNS-01 propagation checks."
            | Array SafeToken
            | default
            = ["1.1.1.1:53", "1.0.0.1:53"],
          dns_propagation_delay
            | doc "Seconds to wait before ACME DNS propagation checks."
            | std.number.Nat
            | default
            = 300,
          dns_propagation_check
            | doc "Verify DNS propagation before Let's Encrypt ACME validation."
            | Bool
            | default
            = true,
          log_level
            | doc "Traefik log level."
            | SafeToken
            | default
            = "INFO",
          reports_enable
            | doc "Enable the ci.onix.computer/reports Traefik router and radicle-ci-reports static-web-server backend."
            | Bool
            | default
            = true,
          reports_hostname
            | doc "Hostname for the Radicle CI reports Traefik router."
            | SafeHostname
            | default
            = "ci.onix.computer",
          reports_url_prefix
            | doc "URL path prefix for Radicle CI reports."
            | onix.NonEmptyString
            | default
            = "/reports",
          reports_directory
            | doc "Directory served by radicle-ci-reports.service."
            | AbsolutePath
            | default
            = "/var/lib/radicle-ci/reports",
          reports_port
            | doc "Loopback HTTP port for radicle-ci-reports.service."
            | onix.Port
            | default
            = 8990,
          reports_user
            | doc "Account running radicle-ci-reports.service."
            | onix.UnixName
            | default
            = "radicle",
          reports_group
            | doc "Group running radicle-ci-reports.service."
            | onix.UnixName
            | default
            = "radicle",
          reports_tailnet_range
            | doc "CIDR allowed to reach ci.onix.computer/reports."
            | SafeToken
            | default
            = "100.64.0.0/10",
          static_servers
            | doc "Optional additional static-web-server instances (keyed by unit suffix)."
            | { _ : StaticServerSpec }
            | default
            = {},
          enable_collie_serve
            | doc "Enable collie-serve.service atomic Tailscale Serve config publisher."
            | Bool
            | default
            = true,
          enable_private_dns_sync
            | doc "Enable ddclient-private.{service,timer} Cloudflare private tailnet A record updater."
            | Bool
            | default
            = true,
          dns_sync_interval_seconds
            | doc "Periodic interval in seconds for ddclient-private.timer."
            | onix.PositiveInteger
            | default
            = 300,
          credentials_mode
            | doc "Credential delivery mode: 'socket (default, zero Clan vars via onix-creds-agent.socket) or 'artifact."
            | credentials.CredentialsMode
            | default
            = 'socket,
          credentials_socket
            | doc "AF_UNIX credential socket path when credentials_mode == 'socket."
            | credentials.SocketPath
            | default
            = "/run/onix-creds/socket",
          traefik_env_path
            | doc "Traefik Cloudflare ACME env file path (CF_API_EMAIL / CF_DNS_API_TOKEN)."
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/traefik/credentials/traefik.env",
          cloudflare_token_path
            | doc "Cloudflare API token path for ddclient-private DNS updates."
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/traefik/credentials/cloudflare_token",
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let resolve_subdomain = fun name svc =>
        if svc.subdomain != "" then svc.subdomain else name
      in
      let service_names =
        cfg.services |> std.record.fields |> std.array.sort std.string.compare
      in
      let private_subdomains =
        let from_services =
          service_names
          |> std.array.flat_map (fun name =>
            let svc = std.record.get name cfg.services in
            if svc.public then [] else [resolve_subdomain name svc]
          )
        in
        let all =
          from_services
          @ cfg.additional_subdomains
          @ (if cfg.traefik_dashboard then ["traefik"] else [])
        in
        all
        |> std.array.fold_left
          (fun acc s => if std.array.elem s acc then acc else acc @ [s])
          []
      in
      let has_public_services =
        service_names
        |> std.array.any (fun name => (std.record.get name cfg.services).public)
      in

      let service_routers =
        service_names
        |> std.array.map (fun name =>
          let svc = std.record.get name cfg.services in
          let sub = resolve_subdomain name svc in
          {
            field = sub,
            value =
              {
                rule = "Host(`%{sub}.%{cfg.domain}`)",
                service = sub,
                entryPoints = ["websecure"],
                tls = { certResolver = "letsencrypt" },
              }
              & (if std.array.length svc.middlewares > 0 then { middlewares = svc.middlewares } else {}),
          }
        )
        |> std.record.from_array
      in
      let dashboard_router =
        if cfg.traefik_dashboard then
          {
            traefik-dashboard = {
              rule = "Host(`traefik.%{cfg.domain}`)",
              service = "api@internal",
              entryPoints = ["websecure"],
              tls = { certResolver = "letsencrypt" },
            },
          }
        else
          {}
      in
      let reports_router =
        if cfg.reports_enable then
          {
            radicle-ci-reports = {
              rule = "Host(`%{cfg.reports_hostname}`) && (Path(`%{cfg.reports_url_prefix}`) || PathPrefix(`%{cfg.reports_url_prefix}/`))",
              service = "radicle-ci-reports",
              entryPoints = ["websecure"],
              middlewares = [
                "radicle-ci-reports-tailnet-only",
                "radicle-ci-reports-strip-prefix",
              ] @ (if cfg.security_headers then ["security-headers"] else []),
              tls = { certResolver = "letsencrypt" },
            },
          }
        else
          {}
      in

      let service_backends =
        service_names
        |> std.array.map (fun name =>
          let svc = std.record.get name cfg.services in
          let sub = resolve_subdomain name svc in
          {
            field = sub,
            value = {
              loadBalancer = {
                passHostHeader = svc.pass_host_header,
                servers = [{ url = "http://localhost:%{std.to_string svc.port}" }],
              },
            },
          }
        )
        |> std.record.from_array
      in
      let reports_backend =
        if cfg.reports_enable then
          {
            radicle-ci-reports = {
              loadBalancer = {
                servers = [{ url = "http://127.0.0.1:%{std.to_string cfg.reports_port}" }],
              },
            },
          }
        else
          {}
      in

      let security_middleware =
        if cfg.security_headers then
          {
            security-headers = {
              headers = {
                customRequestHeaders = {
                  X-Forwarded-Proto = "https",
                },
                customResponseHeaders = {
                  X-Frame-Options = "SAMEORIGIN",
                  X-Content-Type-Options = "nosniff",
                  Strict-Transport-Security = "max-age=31536000; includeSubDomains",
                },
              },
            },
          }
        else
          {}
      in
      let reports_middlewares =
        if cfg.reports_enable then
          {
            radicle-ci-reports-tailnet-only = {
              ipAllowList = {
                sourceRange = [cfg.reports_tailnet_range],
              },
            },
            radicle-ci-reports-strip-prefix = {
              stripPrefix = {
                prefixes = [cfg.reports_url_prefix],
              },
            },
          }
        else
          {}
      in

      let static_yaml =
        std.serialize 'Yaml {
          entryPoints = {
            web = {
              address = "127.0.0.1:%{std.to_string cfg.proxy_http_port}",
              proxyProtocol = {
                trustedIPs = ["127.0.0.1/32"],
              },
              http = {
                redirections = {
                  entryPoint = {
                    to = ":443",
                    scheme = "https",
                  },
                },
              },
            },
            websecure = {
              address = "127.0.0.1:%{std.to_string cfg.proxy_https_port}",
              proxyProtocol = {
                trustedIPs = ["127.0.0.1/32"],
              },
            },
          },
          certificatesResolvers = {
            letsencrypt = {
              acme = {
                email = cfg.acme_email,
                storage = "/var/lib/traefik/acme.json",
                dnsChallenge = {
                  provider = "cloudflare",
                  resolvers = cfg.dns_resolvers,
                  propagation =
                    { delayBeforeChecks = cfg.dns_propagation_delay }
                    & (if !(cfg.dns_propagation_check) then { disableChecks = true } else {}),
                },
              },
            },
          },
          providers = {
            file = {
              directory = "/etc/traefik/dynamic",
              watch = true,
            },
          },
          api = {
            dashboard = cfg.traefik_dashboard,
            insecure = false,
          },
          log = {
            level = cfg.log_level,
          },
          accessLog = {},
        }
      in

      let dynamic_yaml =
        std.serialize 'Yaml {
          http = {
            routers = service_routers & dashboard_router & reports_router,
            services = service_backends & reports_backend,
            middlewares = security_middleware & reports_middlewares,
          },
          tcp = {
            routers = {
              tailnet-ui = {
                entryPoints = ["websecure"],
                rule = "HostSNI(`%{cfg.tailnet_hostname}`)",
                service = "tailnet-ui",
                tls = { passthrough = true },
              },
            },
            services = {
              tailnet-ui = {
                loadBalancer = {
                  servers = [{ address = "%{cfg.tailnet_hostname}:%{std.to_string cfg.serve_https_port}" }],
                },
              },
            },
          },
        }
      in

      let serve_config_json =
        let web_key = "%{cfg.tailnet_hostname}:%{std.to_string cfg.serve_https_port}" in
        std.serialize 'Json {
          TCP = {
            "80" = {
              TCPForward = "127.0.0.1:%{std.to_string cfg.proxy_http_port}",
              ProxyProtocol = 2,
            },
            "443" = {
              TCPForward = "127.0.0.1:%{std.to_string cfg.proxy_https_port}",
              ProxyProtocol = 2,
            },
            "%{std.to_string cfg.serve_https_port}" = {
              HTTPS = true,
            },
          },
          Web = std.record.from_array [
            {
              field = web_key,
              value = {
                Handlers = {
                  "/" = { Proxy = "http://127.0.0.1:%{std.to_string cfg.collie_bridge_port}" },
                  "/wiki/" = { Path = cfg.wiki_public_path },
                },
              },
            },
          ],
        }
      in

      let resolv_conf_lines =
        cfg.dns_resolvers
        |> std.array.map (fun r =>
          let host = std.array.first (std.string.split ":" r) in
          "nameserver %{host}"
        )
        |> std.string.join "\n"
      in

      let run_traefik_nu = m%"
        #!%{p.nushell}/bin/nu
        mkdir /run/traefik
        %{nu_quote "%{resolv_conf_lines}\n"} | save -f /run/traefik/resolv.conf

        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let env_path = if ($cred_dir | is-not-empty) and (($cred_dir | path join "traefik-env") | path exists) {
          $cred_dir | path join "traefik-env"
        } else {
          %{nu_quote cfg.traefik_env_path}
        }

        mut extra_env = {}
        if ($env_path | path exists) {
          let lines = (open --raw $env_path | lines)
          for raw in $lines {
            let line = ($raw | str trim)
            if ($line | is-empty) or ($line | str starts-with "#") {
              continue
            }
            if ($line | str contains "=") {
              let parts = ($line | split row --number 2 "=")
              let k = ($parts | get 0 | str trim)
              let v = ($parts | get 1 | str trim | str trim --char '"' | str trim --char "'")
              if ($k | is-not-empty) {
                $extra_env = ($extra_env | upsert $k $v)
              }
            }
          }
        }

        with-env $extra_env {
          exec %{p.traefik}/bin/traefik --configFile=/etc/traefik/static.yaml
        }
      "% in

      let collie_serve_publish_nu = m%"
        #!%{p.nushell}/bin/nu
        # This unit owns the complete Tailscale Serve config and replaces it atomically.
        ^%{p.curl}/bin/curl --fail --silent --show-error --max-time 10 --unix-socket %{nu_quote cfg.tailscale_api_socket} --header "Content-Type: application/json" --data-binary @/etc/traefik/desktop-tailnet-serve.json "http://local-tailscaled.sock/localapi/v0/serve-config"
      "% in

      let private_subdomains_nu =
        private_subdomains |> std.array.map nu_quote |> std.string.join ", "
      in
      let ddclient_private_nu = m%"
        #!%{p.nushell}/bin/nu
        let subdomains = [%{private_subdomains_nu}]
        if ($subdomains | is-empty) {
          exit 0
        }

        mut ts_ip = ""
        for _ in 1..30 {
          let res = (^%{p.tailscale}/bin/tailscale ip -4 | complete)
          if $res.exit_code == 0 {
            let first_ip = ($res.stdout | lines | first | default "" | str trim)
            if ($first_ip | is-not-empty) {
              $ts_ip = $first_ip
              break
            }
          }
          sleep 2sec
        }
        if ($ts_ip | is-empty) {
          print -e "ddclient-private: Tailscale IPv4 unavailable after 60s"
          exit 1
        }

        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let token_file = if ($cred_dir | is-not-empty) and (($cred_dir | path join "cloudflare_token") | path exists) {
          $cred_dir | path join "cloudflare_token"
        } else {
          %{nu_quote cfg.cloudflare_token_path}
        }
        let token = (open --raw $token_file | str trim)
        if ($token | is-empty) {
          print -e "ddclient-private: empty cloudflare_token credential"
          exit 1
        }

        def cf [method: string, path: string, body?: string] {
          let base = [
            "--silent", "--show-error", "--request", $method,
            "--header", $"Authorization: Bearer ($token)",
            "--header", "Content-Type: application/json",
          ]
          let req = if ($body != null) and ($body | is-not-empty) {
            $base | append ["--data", $body]
          } else {
            $base
          }
          let resp = (^%{p.curl}/bin/curl ...$req $"https://api.cloudflare.com/client/v4/($path)" | from json)
          if ($resp | get -o success | default false) != true {
            print -e $"ddclient-private: Cloudflare ($method) ($path) failed"
            exit 1
          }
          $resp
        }

        let zones = (cf "GET" %{nu_quote "zones?name=%{cfg.domain}"} | get -o result | default [])
        if ($zones | is-empty) {
          print -e "ddclient-private: zone %{cfg.domain} not found"
          exit 1
        }
        let zone_id = ($zones | first | get id)

        for sub in $subdomains {
          let fqdn = $"($sub).%{cfg.domain}"
          let recs = (cf "GET" $"zones/($zone_id)/dns_records?type=A&name=($fqdn)" | get -o result | default [])
          let payload = ({ type: "A", name: $fqdn, content: $ts_ip, ttl: 1, proxied: false } | to json -r)
          if ($recs | is-empty) {
            cf "POST" $"zones/($zone_id)/dns_records" $payload | ignore
            print $"created A ($fqdn) -> ($ts_ip)"
          } else {
            let rec = ($recs | first)
            if (($rec | get -o content | default "") != $ts_ip) or (($rec | get -o proxied | default false) != false) {
              cf "PUT" $"zones/($zone_id)/dns_records/($rec.id)" $payload | ignore
              print $"updated A ($fqdn) -> ($ts_ip)"
            }
          }
        }
      "% in

      let traefik_env_cred =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "traefik-env" cfg.traefik_env_path).directive
      in
      let traefik_ordering =
        credentials.socket_unit_ordering
          cfg.credentials_mode
          ["network-online.target", "tailscaled.service"]
          ["network-online.target", "tailscaled.service"]
      in
      let cf_dns_cred =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "cloudflare_token" cfg.cloudflare_token_path).directive
      in
      let dns_ordering =
        credentials.socket_unit_ordering
          cfg.credentials_mode
          ["network-online.target", "tailscaled.service", "traefik.service"]
          ["network-online.target"]
      in

      let collie_unit =
        if cfg.enable_collie_serve then
          {
            "collie-serve.service" = {
              sections = {
                Unit = {
                  Description = "Desktop tailnet proxy and wiki front door (Tailscale Serve)",
                  After = ["tailscaled.service", "traefik.service", "network-online.target"],
                  Requires = ["tailscaled.service", "traefik.service"],
                  StartLimitIntervalSec = "1200",
                  StartLimitBurst = "30",
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "true",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/traefik/bin/collie-serve-publish.nu",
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

      let reports_unit =
        if cfg.reports_enable then
          {
            "radicle-ci-reports.service" = {
              sections = {
                Unit = {
                  Description = "Serve private Radicle CI reports through the local Traefik backend",
                  After = "radicle-ci-broker.service",
                  Wants = "radicle-ci-broker.service",
                  RequiresMountsFor = cfg.reports_directory,
                },
                Service = {
                  ExecStart = "%{p."static-web-server"}/bin/static-web-server --host 127.0.0.1 --port %{std.to_string cfg.reports_port} --root %{cfg.reports_directory} --log-level info --directory-listing false --disable-symlinks true --ignore-hidden-files true",
                  User = cfg.reports_user,
                  Group = cfg.reports_group,
                  WorkingDirectory = cfg.reports_directory,
                  Restart = "on-failure",
                  RestartSec = "5s",
                  MemoryMax = "256M",
                  CPUQuota = "100%",
                  AmbientCapabilities = "",
                  CapabilityBoundingSet = "",
                  IPAddressAllow = ["localhost"],
                  IPAddressDeny = ["any"],
                  LockPersonality = "true",
                  MemoryDenyWriteExecute = "true",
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
                  ReadOnlyPaths = [cfg.reports_directory],
                  RemoveIPC = "true",
                  RestrictAddressFamilies = ["AF_INET", "AF_UNIX"],
                  RestrictNamespaces = "true",
                  RestrictRealtime = "true",
                  RestrictSUIDSGID = "true",
                  SystemCallArchitectures = "native",
                  UMask = "0077",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in

      let static_server_names =
        cfg.static_servers |> std.record.fields |> std.array.sort std.string.compare
      in
      let static_server_units =
        static_server_names
        |> std.array.map (fun suffix =>
          let spec = std.record.get suffix cfg.static_servers in
          let unit_name = if suffix == "default" then "static-server.service" else "static-server-%{suffix}.service" in
          let listing_flag = if spec.directory_listing then "true" else "false" in
          {
            field = unit_name,
            value = {
              sections = {
                Unit = {
                  Description = "Static file server (%{suffix})",
                  After = "network.target",
                },
                Service = {
                  ExecStart = "%{p."static-web-server"}/bin/static-web-server --host %{spec.host} --port %{std.to_string spec.port} --root %{spec.directory} --log-level info --directory-listing %{listing_flag}",
                  Restart = "always",
                  RestartSec = "3",
                  User = "nobody",
                  Group = "nogroup",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectSystem = "strict",
                  ReadOnlyPaths = [spec.directory],
                  NoNewPrivileges = "true",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        )
        |> std.record.from_array
      in
      let static_server_tmpfiles =
        static_server_names
        |> std.array.map (fun suffix =>
          let spec = std.record.get suffix cfg.static_servers in
          "d %{spec.directory} 0755 nobody nogroup -"
        )
      in
      let static_server_ports =
        static_server_names
        |> std.array.flat_map (fun suffix =>
          let spec = std.record.get suffix cfg.static_servers in
          if spec.open_firewall then [spec.port] else []
        )
      in

      let ddclient_units =
        if cfg.enable_private_dns_sync && std.array.length private_subdomains > 0 then
          {
            "ddclient-private.service" = {
              sections = {
                Unit =
                  {
                    Description = "Dynamic DNS Client (Private/Tailscale domains)",
                    PartOf = "traefik.service",
                  }
                  & dns_ordering,
                Service = {
                  Type = "oneshot",
                  LoadCredential = [cf_dns_cred],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/traefik/bin/ddclient-private.nu",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  NoNewPrivileges = "true",
                },
              },
            },
            "ddclient-private.timer" = {
              sections = {
                Unit = {
                  Description = "Periodic Dynamic DNS update for private Tailscale domains",
                },
                Timer = {
                  OnBootSec = "2min",
                  OnUnitActiveSec = "%{std.to_string cfg.dns_sync_interval_seconds}s",
                },
              },
              wanted_by = ["timers.target"],
            },
          }
        else
          {}
      in

      let artifact_specs =
        [{ path = cfg.traefik_env_path, secret = true }]
        @ (if cfg.enable_private_dns_sync then [{ path = cfg.cloudflare_token_path, secret = true }] else [])
      in

      {
        output =
          {
            host = {
              users.traefik = {
                group = "traefik",
                home = "/var/lib/traefik",
                description = "Traefik reverse proxy",
              },
              groups.traefik = {},
              packages = [
                p.traefik,
                p."static-web-server",
                p.curl,
                p.dnsutils,
                p.tailscale,
                p.nushell,
              ],
              tmpfiles =
                [
                  "d /var/lib/traefik 0700 traefik traefik -",
                  "d /run/traefik 0755 traefik traefik -",
                ]
                @ (if cfg.reports_enable then ["d %{cfg.reports_directory} 0750 %{cfg.reports_user} %{cfg.reports_group} -"] else [])
                @ static_server_tmpfiles,
              firewall = {
                trusted_interfaces = ["tailscale0"],
                allowed_tcp_ports =
                  (if has_public_services then [80, 443] else [])
                  @ static_server_ports,
                interfaces = {
                  tailscale0 = {
                    allowed_tcp_ports = [80, 443],
                  },
                },
              },
              files = {
                "traefik/static.yaml".text = static_yaml,
                "traefik/dynamic/tailnet-proxy.yaml".text = dynamic_yaml,
                "traefik/desktop-tailnet-serve.json".text = serve_config_json,
                "traefik/bin/run-traefik.nu" = { text = run_traefik_nu, mode = "0755" },
                "traefik/bin/collie-serve-publish.nu" = { text = collie_serve_publish_nu, mode = "0755" },
                "traefik/bin/ddclient-private.nu" = { text = ddclient_private_nu, mode = "0755" },
              },
              units =
                {
                  "traefik.service" = {
                    sections = {
                      Unit =
                        {
                          Description = "Traefik reverse proxy (Tailscale Serve front door)",
                        }
                        & traefik_ordering,
                      Service = {
                        Type = "simple",
                        User = "traefik",
                        Group = "traefik",
                        StateDirectory = "traefik",
                        RuntimeDirectory = "traefik",
                        LoadCredential = [traefik_env_cred],
                        Environment = [
                          "GODEBUG=netdns=go",
                          "RESOLV_CONF_PATH=/run/traefik/resolv.conf",
                        ],
                        ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/traefik/bin/run-traefik.nu",
                        Restart = "on-failure",
                        RestartSec = "5s",
                        NoNewPrivileges = "true",
                        PrivateTmp = "true",
                        ProtectHome = "true",
                        ProtectSystem = "strict",
                        ReadWritePaths = ["/var/lib/traefik", "/run/traefik"],
                        LockPersonality = "true",
                        RestrictSUIDSGID = "true",
                      },
                    },
                    wanted_by = ["multi-user.target"],
                  },
                }
                & collie_unit
                & reports_unit
                & static_server_units
                & ddclient_units,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        curl = "/nix/store/00000000000000000000000000000000-curl",
        dnsutils = "/nix/store/00000000000000000000000000000000-dnsutils",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        "static-web-server" = "/nix/store/00000000000000000000000000000000-static-web-server",
        tailscale = "/nix/store/00000000000000000000000000000000-tailscale",
        traefik = "/nix/store/00000000000000000000000000000000-traefik",
      }
      in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "traefik-tailnet-proxy",
              role_name = 'host,
              instance_name = "traefik-tailnet-proxy",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let sample = sample_out.host | onix.host.HostOutput in
      let with_static =
        (
          impl (
            onix.testing.mock_args {
              service = "traefik-tailnet-proxy",
              role_name = 'host,
              instance_name = "traefik-tailnet-proxy",
              machine_name = "britton-desktop",
              settings = defaults & {
                static_servers | force = {
                  demo = {
                    directory = "/var/www/demo",
                    port = 8099,
                    host = "127.0.0.1",
                    open_firewall = false,
                    directory_listing = false,
                  },
                },
              },
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let traefik_svc = sample.units."traefik.service".sections.Service in
      let reports_svc = sample.units."radicle-ci-reports.service".sections.Service in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # JSON-serializable defaults & zero-Nix / zero-Clan-vars invariants
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sample_out,
        credentials.assert_zero_clan_vars sample_out,
        !(std.record.has_field "artifacts" sample_out),

        # Traefik static/dynamic YAML & file-provider directory watching
        std.string.contains "127.0.0.1:18080" sample.files."traefik/static.yaml".text,
        std.string.contains "127.0.0.1:18443" sample.files."traefik/static.yaml".text,
        std.string.contains "/etc/traefik/dynamic" sample.files."traefik/static.yaml".text,
        std.string.contains "Host(`home.onix.computer`)" sample.files."traefik/dynamic/tailnet-proxy.yaml".text,
        std.string.contains "Host(`ci.onix.computer`)" sample.files."traefik/dynamic/tailnet-proxy.yaml".text,
        std.string.contains "HostSNI(`britton-desktop.bison-tailor.ts.net`)" sample.files."traefik/dynamic/tailnet-proxy.yaml".text,
        std.string.contains "100.64.0.0/10" sample.files."traefik/dynamic/tailnet-proxy.yaml".text,
        traefik_svc.LoadCredential == ["traefik-env:/run/onix-creds/socket"],

        # collie-serve atomic Tailscale Serve config & publisher
        std.string.contains "127.0.0.1:8787" sample.files."traefik/desktop-tailnet-serve.json".text,
        std.string.contains "/home/brittonr/.local/state/onix-wiki/tailscale/public" sample.files."traefik/desktop-tailnet-serve.json".text,
        sample.units."collie-serve.service".sections.Service.RemainAfterExit == "true",
        std.string.contains "collie-serve-publish.nu" sample.units."collie-serve.service".sections.Service.ExecStart,

        # radicle-ci-reports static-web-server backend & optional static-server instance
        std.string.contains "--port 8990 --root /var/lib/radicle-ci/reports" reports_svc.ExecStart,
        reports_svc.MemoryMax == "256M",
        std.record.has_field "static-server-demo.service" with_static.units,
        std.string.contains "--port 8099 --root /var/www/demo" with_static.units."static-server-demo.service".sections.Service.ExecStart,

        # ddclient-private timer + tailscale0 firewall
        sample.units."ddclient-private.timer".wanted_by == ["timers.target"],
        sample.units."ddclient-private.service".sections.Service.LoadCredential == ["cloudflare_token:/run/onix-creds/socket"],
        sample.firewall.interfaces.tailscale0.allowed_tcp_ports == [80, 443],

        # Negative contract validation
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { proxy_http_port | force = 18443, proxy_https_port | force = 18443 }))
          "must be distinct",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { acme_email | force = "invalid-email" }))
          "valid email",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
