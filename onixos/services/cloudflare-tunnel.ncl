# Native OnixOS Cloudflare Tunnel client (`cloudflared-tunnel-<name>.service`,
# aliased to `cloudflared.service`) for public ingress to loopback backends.
#
# Emits:
# - `/etc/cloudflared/<tunnel_name>.yaml` mapping public hostnames (e.g.
#   `vault.robitzs.ch`, `auth.robitzs.ch`, `buildbot.blr.dev`,
#   `matrix.onix.computer`, `onix.computer`, `git.onix.computer`) to loopback
#   backends plus a catch-all `http_status:404` rule
# - Hardened `cloudflared-tunnel-<tunnel_name>.service` + `.target` using
#   systemd `LoadCredential=` for either credentials JSON (`credentials.json`)
#   or remotely-managed tunnel token (`tunnel-token`) — never inline secrets
# - Optional `cloudflare-tunnel-setup-<tunnel_name>.service` running a pure
#   Nushell DNS/tunnel bootstrapper (zero bash/jq/Python) via
#   `LoadCredential=api_token`
#
# Parity target: modules/cloudflare-tunnel/default.nix +
# inventory/services/services.ncl (`aspen1-services`) + nixpkgs cloudflared.nix.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_secret_file_path = credentials.is_valid_non_store_secret_path in
  let is_tunnel_name = fun v =>
    std.is_string v && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$" v
  in
  let is_hostname = fun v =>
    std.is_string v
    && std.string.is_match "^(\\*\\.)?[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$" v
  in
  let is_valid_ingress_target = fun v =>
    (std.is_string v && std.string.length v > 0)
    || (
      std.is_record v
      && std.record.has_field "service" v
      && std.is_string v.service
      && std.string.length v.service > 0
    )
  in
  let is_edge_ip_version = fun v =>
    std.is_string v && (v == "auto" || v == "4" || v == "6")
  in
  let is_protocol = fun v =>
    std.is_string v && (v == "auto" || v == "http2" || v == "quic")
  in
  let SecretFilePath = credentials.NonStoreSecretPath in
  let TunnelName = std.contract.from_predicate is_tunnel_name in
  let IngressTarget = std.contract.from_predicate is_valid_ingress_target in
  let EdgeIpVersion = std.contract.from_predicate is_edge_ip_version in
  let TransportProtocol = std.contract.from_predicate is_protocol in
  let forbidden_secret_fields = [
    "api_token",
    "tunnel_token",
    "tunnel_secret",
    "credentials_json",
    "secret_key",
    "password",
    "token",
    "private_key",
    "cert_pem",
  ]
  in
  let _validate_settings_impl = fun cfg machine_name =>
    let tunnel_name =
      if std.record.has_field "tunnel_name" cfg then cfg.tunnel_name else machine_name
    in
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let hostnames = std.record.fields cfg.ingress in
    let bad_hostnames = hostnames |> std.array.filter (fun h => !(is_hostname h)) in
    let bad_targets =
      cfg.ingress
      |> std.record.values
      |> std.array.filter (fun t => !(is_valid_ingress_target t))
    in
    let has_creds = std.record.has_field "credentials_file" cfg in
    let has_token = std.record.has_field "token_file" cfg in
    if std.array.length present_forbidden > 0 then
      'Error { message = "cloudflare-tunnel rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_tunnel_name tunnel_name) then
      'Error { message = "cloudflare-tunnel tunnel_name '%{tunnel_name}' must match [A-Za-z0-9][A-Za-z0-9._-]{0,63}" }
    else if has_creds && has_token then
      'Error { message = "cloudflare-tunnel credentials_file and token_file are mutually exclusive" }
    else if has_creds && credentials.is_forbidden_secret_path cfg.credentials_file then
      'Error { message = "cloudflare-tunnel credentials_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if has_creds && !(is_secret_file_path cfg.credentials_file) then
      'Error { message = "cloudflare-tunnel credentials_file must be an absolute non-store path" }
    else if has_token && credentials.is_forbidden_secret_path cfg.token_file then
      'Error { message = "cloudflare-tunnel token_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if has_token && !(is_secret_file_path cfg.token_file) then
      'Error { message = "cloudflare-tunnel token_file must be an absolute non-store path" }
    else if std.record.has_field "certificate_file" cfg && credentials.is_forbidden_secret_path cfg.certificate_file then
      'Error { message = "cloudflare-tunnel certificate_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.record.has_field "certificate_file" cfg && !(is_secret_file_path cfg.certificate_file) then
      'Error { message = "cloudflare-tunnel certificate_file must be an absolute non-store path" }
    else if cfg.setup_enable && has_token then
      'Error { message = "cloudflare-tunnel setup_enable cannot be combined with token_file (setup manages local credentials JSON)" }
    else if cfg.setup_enable && !(std.record.has_field "api_token_file" cfg) then
      'Error { message = "cloudflare-tunnel setup_enable = true requires api_token_file" }
    else if std.record.has_field "api_token_file" cfg && credentials.is_forbidden_secret_path cfg.api_token_file then
      'Error { message = "cloudflare-tunnel api_token_file rejects raw /run/secrets paths; use /run/artifacts/<artifact>/<file>" }
    else if std.record.has_field "api_token_file" cfg && !(is_secret_file_path cfg.api_token_file) then
      'Error { message = "cloudflare-tunnel api_token_file must be an absolute non-store path" }
    else if !(has_token) && std.array.length hostnames == 0 then
      'Error { message = "cloudflare-tunnel requires at least one ingress hostname in credentials-file mode" }
    else if std.array.length bad_hostnames > 0 then
      'Error { message = "cloudflare-tunnel invalid ingress hostname(s): %{std.string.join ", " bad_hostnames}" }
    else if std.array.length bad_targets > 0 then
      'Error { message = "cloudflare-tunnel ingress targets must be a non-empty service string or record with non-empty service" }
    else if !(is_edge_ip_version cfg.edge_ip_version) then
      'Error { message = "cloudflare-tunnel edge_ip_version must be one of auto, 4, 6" }
    else if !(is_protocol cfg.protocol) then
      'Error { message = "cloudflare-tunnel protocol must be one of auto, http2, quic" }
    else if !(std.is_string cfg.default_service) || std.string.length cfg.default_service == 0 then
      'Error { message = "cloudflare-tunnel default_service must be a non-empty catch-all service (e.g. http_status:404)" }
    else
      'Ok
  in
  let default_ingress = {
    "vault.robitzs.ch" = "http://127.0.0.1:8222",
    "auth.robitzs.ch" = "http://127.0.0.1:9081",
    "buildbot.blr.dev" = "http://127.0.0.1:8010",
    "matrix.onix.computer" = "http://127.0.0.1:8008",
    "onix.computer" = "http://127.0.0.1:8008",
    "git.onix.computer" = "http://127.0.0.1:8080",
  }
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/cloudflare-tunnel",
        description = "Native OnixOS Cloudflare Tunnel ingress daemon (cloudflared-tunnel-<name>.service) with declarative YAML ingress config, LoadCredential credentials/token loading, strict systemd hardening, and optional Nushell DNS/tunnel bootstrapper.",
        categories = ["ingress", "networking", "cloudflare"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use modules/cloudflare-tunnel/default.nix and nixpkgs services.cloudflared; this module emits native OnixOS systemd-host units, /etc/cloudflared/<name>.yaml, LoadCredential wiring, and optional pure-Nushell setup service.",
          },
        ],
      },
      packages = [
        "cloudflared",
        "coreutils",
        "curl",
        "nushell",
        "openssl",
      ],
      roles.host = {
        tunnel_name
          | doc "Cloudflare tunnel name used for unit names, /etc/cloudflared/<name>.yaml, and default /var/lib/cloudflared/<name>.json (defaults to args.machine_name)."
          | TunnelName
          | optional,
        ingress
          | doc "Map of public hostname to loopback backend URL string or `{ service, path?, origin_request? }` rule."
          | { _ : IngressTarget }
          | default
          = default_ingress,
        default_service
          | doc "Catch-all service appended at the end of the ingress list."
          | onix.NonEmptyString
          | default
          = "http_status:404",
        credentials_file
          | doc "Absolute non-store path to the cloudflared tunnel credentials JSON loaded via LoadCredential=credentials.json (defaults to /var/lib/cloudflared/<tunnel_name>.json when token_file is omitted)."
          | SecretFilePath
          | optional,
        token_file
          | doc "Optional absolute non-store path to a Cloudflare tunnel token loaded via LoadCredential=tunnel-token (mutually exclusive with credentials_file)."
          | SecretFilePath
          | optional,
        certificate_file
          | doc "Optional absolute non-store path to origin cert.pem loaded via LoadCredential=cert.pem."
          | SecretFilePath
          | optional,
        edge_ip_version
          | doc "IP version for Cloudflare edge connections (\"auto\", \"4\", or \"6\")."
          | EdgeIpVersion
          | default
          = "4",
        protocol
          | doc "Transport protocol to Cloudflare edge (\"auto\", \"http2\", or \"quic\")."
          | TransportProtocol
          | default
          = "auto",
        warp_routing_enable
          | doc "Enable Cloudflare WARP private-network routing in tunnel config."
          | Bool
          | default
          = false,
        origin_request
          | doc "Optional default originRequest settings applied to all ingress rules."
          | { _ : Dyn }
          | default
          = {},
        alias_default_unit
          | doc "Expose a `cloudflared.service` unit alias pointing to `cloudflared-tunnel-<name>.service`."
          | Bool
          | default
          = true,
        setup_enable
          | doc "Emit optional `cloudflare-tunnel-setup-<name>.service` (pure Nushell) to create/reuse the tunnel, sync CNAME DNS records, and write credentials JSON."
          | Bool
          | default
          = false,
        api_token_file
          | doc "Absolute non-store path to Cloudflare API token loaded via LoadCredential=api_token when setup_enable = true."
          | SecretFilePath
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
      let tunnel_name =
        if std.record.has_field "tunnel_name" cfg then cfg.tunnel_name else args.machine_name
      in
      let service_unit_name = "cloudflared-tunnel-%{tunnel_name}.service" in
      let target_unit_name = "cloudflared-tunnel-%{tunnel_name}.target" in
      let setup_unit_name = "cloudflare-tunnel-setup-%{tunnel_name}.service" in
      let config_rel_path = "cloudflared/%{tunnel_name}.yaml" in
      let config_abs_path = "/etc/%{config_rel_path}" in
      let setup_rel_path = "cloudflared/%{tunnel_name}-setup.nu" in
      let setup_abs_path = "/etc/%{setup_rel_path}" in
      let use_token = std.record.has_field "token_file" cfg in
      let creds_source_path =
        if std.record.has_field "credentials_file" cfg then
          cfg.credentials_file
        else
          "/var/lib/cloudflared/%{tunnel_name}.json"
      in
      let sorted_hostnames =
        cfg.ingress
        |> std.record.fields
        |> std.array.sort std.string.compare
      in
      let ingress_entries =
        (
          sorted_hostnames
          |> std.array.map (fun host =>
            let target = std.record.get host cfg.ingress in
            if std.is_string target then
              {
                hostname = host,
                service = target,
              }
            else
              let base = {
                hostname = host,
                service = target.service,
              }
              in
              let with_path =
                if std.record.has_field "path" target then
                  base & { path = target.path }
                else
                  base
              in
              if std.record.has_field "origin_request" target then
                with_path & { originRequest = target.origin_request }
              else
                with_path
          )
        )
        @ [{ service = cfg.default_service }]
      in
      let base_yaml_config =
        {
          tunnel = tunnel_name,
          ingress = ingress_entries,
        }
        & (
          if !use_token then
            {
              "credentials-file" = "/run/credentials/%{service_unit_name}/credentials.json",
            }
          else
            {}
        )
        & (if cfg.warp_routing_enable then { "warp-routing" = { enabled = true } } else {})
        & (if std.array.length (std.record.fields cfg.origin_request) > 0 then { originRequest = cfg.origin_request } else {})
      in
      let config_yaml = std.serialize 'Yaml base_yaml_config in
      let has_cert = std.record.has_field "certificate_file" cfg in
      let load_credentials =
        (
          if use_token then
            [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "tunnel-token" cfg.token_file).directive]
          else
            [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "credentials.json" creds_source_path).directive]
        )
        @ (
          if has_cert then
            [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "cert.pem" cfg.certificate_file).directive]
          else
            []
        )
      in
      let env_list =
        [
          "TUNNEL_EDGE_IP_VERSION=%{cfg.edge_ip_version}",
          "TUNNEL_TRANSPORT_PROTOCOL=%{cfg.protocol}",
        ]
        @ (if has_cert then ["TUNNEL_ORIGIN_CERT=%d/cert.pem"] else [])
      in
      let exec_start =
        if use_token then
          "%{p.cloudflared}/bin/cloudflared tunnel --config %{config_abs_path} --no-autoupdate run --token-file %d/tunnel-token"
        else
          "%{p.cloudflared}/bin/cloudflared tunnel --config %{config_abs_path} --no-autoupdate run"
      in
      let hostnames_nu_list =
        "["
        ++ (sorted_hostnames |> std.array.map nu_quote |> std.string.join ", ")
        ++ "]"
      in
      let setup_script = m%"
          #!%{p.nushell}/bin/nu
          # Cloudflare tunnel bootstrapper: ensures tunnel exists, syncs proxied CNAME
          # records for configured ingress hostnames, and writes tunnel credentials JSON.
          let tunnel_name = %{nu_quote tunnel_name}
          let creds_file = %{nu_quote creds_source_path}
          let hostnames = %{hostnames_nu_list}
          let api_token = (open --raw ($env.CREDENTIALS_DIRECTORY | path join "api_token") | str trim)

          def base_domain [host: string] {
            let clean = ($host | str replace --regex '^\*\.' '')
            let parts = ($clean | split row ".")
            let n = ($parts | length)
            $"($parts | get ($n - 2)).($parts | get ($n - 1))"
          }

          def cf_api [method: string, path: string, body?: string] {
            let url = $"https://api.cloudflare.com/client/v4/($path)"
            let res = (
              if ($body | is-not-empty) {
                ^%{p.curl}/bin/curl --silent --show-error --request $method --header $"Authorization: Bearer ($api_token)" --header "Content-Type: application/json" --data $body $url | complete
              } else {
                ^%{p.curl}/bin/curl --silent --show-error --request $method --header $"Authorization: Bearer ($api_token)" --header "Content-Type: application/json" $url | complete
              }
            )
            if $res.exit_code != 0 {
              return { ok: false, error: $res.stderr, data: {} }
            }
            let parsed = (try { $res.stdout | from json } catch { { success: false } })
            if ($parsed | get -o success | default false) {
              { ok: true, error: "", data: $parsed }
            } else {
              { ok: false, error: ($parsed | get -o errors | default [] | to json -r), data: $parsed }
            }
          }

          let verify = (cf_api "GET" "user/tokens/verify")
          if not $verify.ok {
            if ($creds_file | path exists) {
              print $"WARNING: API token verification failed, preserving existing ($creds_file)"
              exit 0
            }
            print -e $"ERROR: API token verification failed and no credentials at ($creds_file): ($verify.error)"
            exit 1
          }

          if ($hostnames | is-empty) {
            print -e "ERROR: no hostnames configured"
            exit 1
          }

          let first_domain = (base_domain ($hostnames | first))
          let zone_lookup = (cf_api "GET" $"zones?name=($first_domain)")
          let zones = ($zone_lookup.data | get -o result | default [])
          if (not $zone_lookup.ok) or ($zones | is-empty) {
            print -e $"ERROR: could not find Cloudflare zone for ($first_domain)"
            exit 1
          }
          let account_id = ($zones | first | get account.id)

          mut tunnel_id = ""
          mut tunnel_secret = ""
          if ($creds_file | path exists) {
            let existing = (open $creds_file)
            if ($existing | get -o AccountTag | default "") == $account_id {
              $tunnel_id = ($existing | get -o TunnelID | default "")
              $tunnel_secret = ($existing | get -o TunnelSecret | default "")
            } else {
              rm -f $creds_file
            }
          }

          if ($tunnel_id | is-empty) {
            let list_resp = (cf_api "GET" $"accounts/($account_id)/cfd_tunnel?name=($tunnel_name)")
            let active = (($list_resp.data | get -o result | default []) | where { |t| ($t | get -o deleted_at) == null })
            if ($active | is-not-empty) {
              let first_tunnel = ($active | first)
              $tunnel_id = ($first_tunnel | get id)
              $tunnel_secret = ($first_tunnel | get -o credentials_file.TunnelSecret | default "")
              if ($tunnel_secret | is-empty) {
                print -e $"ERROR: tunnel ($tunnel_name) exists remotely without retrievable secret"
                exit 1
              }
            } else {
              $tunnel_secret = (^%{p.openssl}/bin/openssl rand -base64 32 | str trim)
              let payload = ({ name: $tunnel_name, tunnel_secret: $tunnel_secret } | to json -r)
              let created = (cf_api "POST" $"accounts/($account_id)/cfd_tunnel" $payload)
              if not $created.ok {
                print -e $"ERROR: failed to create tunnel ($tunnel_name): ($created.error)"
                exit 1
              }
              $tunnel_id = ($created.data | get result.id)
            }
          }

          let target_cname = $"($tunnel_id).cfargotunnel.com"
          for host in $hostnames {
            let dom = (base_domain $host)
            let sub = (if $host == $dom { "@" } else { $host | str replace --regex $'\.($dom | str replace --all "." "\\.")$' '' })
            let zresp = (cf_api "GET" $"zones?name=($dom)")
            let zlist = ($zresp.data | get -o result | default [])
            if (not $zresp.ok) or ($zlist | is-empty) {
              print -e $"ERROR: could not find zone for ($dom)"
              exit 1
            }
            let zid = ($zlist | first | get id)
            let recs = (cf_api "GET" $"zones/($zid)/dns_records?name=($host)").data | get -o result | default []
            let cnames = ($recs | where type == "CNAME")
            let want_payload = ({ type: "CNAME", name: $sub, content: $target_cname, proxied: true } | to json -r)

            if ($cnames | is-not-empty) {
              let cur = ($cnames | first)
              if ($cur | get -o content | default "") != $target_cname {
                let upd = (cf_api "PUT" $"zones/($zid)/dns_records/($cur.id)" $want_payload)
                if not $upd.ok {
                  print -e $"ERROR: failed updating CNAME for ($host): ($upd.error)"
                  exit 1
                }
              }
            } else {
              for conflict in ($recs | where { |r| $r.type == "A" or $r.type == "AAAA" }) {
                cf_api "DELETE" $"zones/($zid)/dns_records/($conflict.id)" | ignore
              }
              let ins = (cf_api "POST" $"zones/($zid)/dns_records" $want_payload)
              if not $ins.ok {
                print -e $"ERROR: failed creating CNAME for ($host): ($ins.error)"
                exit 1
              }
            }
          }

          let creds_dir = ($creds_file | path dirname)
          mkdir $creds_dir
          let creds_json = ({ AccountTag: $account_id, TunnelID: $tunnel_id, TunnelSecret: $tunnel_secret } | to json)
          $creds_json | save --force $creds_file
          ^%{p.coreutils}/bin/chmod 600 $creds_file
          print $"Cloudflare tunnel setup complete for ($tunnel_name)"
        "%
      in
      let setup_files =
        if cfg.setup_enable then
          {
            "%{setup_rel_path}" = {
              text = setup_script,
              mode = "0755",
            },
          }
        else
          {}
      in
      let setup_units =
        if cfg.setup_enable then
          {
            "%{setup_unit_name}" = {
              sections = {
                Unit = {
                  Description = "Setup Cloudflare tunnel %{tunnel_name}",
                  After = credentials.append_unit_dep cfg.credentials_mode ["network-online.target"],
                  Wants = credentials.append_unit_dep cfg.credentials_mode ["network-online.target"],
                  Before = [service_unit_name],
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "true",
                  StateDirectory = "cloudflared",
                  StateDirectoryMode = "0700",
                  LoadCredential = [(credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "api_token" cfg.api_token_file).directive],
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file %{setup_abs_path}",
                  Restart = "on-failure",
                  RestartSec = "30s",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  NoNewPrivileges = "true",
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                  ReadWritePaths = ["/var/lib/cloudflared"],
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let service_after =
        credentials.append_unit_dep
          cfg.credentials_mode
          (
            ["network.target", "network-online.target"]
            @ (if cfg.setup_enable then [setup_unit_name] else [])
          )
      in
      let service_wants =
        credentials.append_unit_dep
          cfg.credentials_mode
          (
            ["network.target", "network-online.target"]
            @ (if cfg.setup_enable then [setup_unit_name] else [])
          )
      in
      let aliases =
        if cfg.alias_default_unit then
          { "cloudflared.service" = service_unit_name }
        else
          {}
      in
      let artifact_specs =
        (if use_token then [{ path = cfg.token_file, secret = true }] else [{ path = creds_source_path, secret = true }])
        @ (if std.record.has_field "certificate_file" cfg then [{ path = cfg.certificate_file, secret = true }] else [])
        @ (
          if cfg.setup_enable && std.record.has_field "api_token_file" cfg then
            [{ path = cfg.api_token_file, shared = true, secret = true }]
          else
            []
        )
      in
      {
        output =
          {
            host = {
              packages =
                [p.cloudflared]
                @ (if cfg.setup_enable then [p.nushell] else []),
              tmpfiles =
                if !use_token then
                  ["d /var/lib/cloudflared 0700 root root -"]
                else
                  [],
              files =
                {
                  "%{config_rel_path}".text = config_yaml,
                }
                & setup_files,
              units =
                {
                  "%{service_unit_name}" = {
                    sections = {
                      Unit = {
                        Description = "Cloudflare Tunnel client (%{tunnel_name})",
                        After = service_after,
                        Wants = service_wants,
                      },
                      Service = {
                        Type = "simple",
                        DynamicUser = "true",
                        RuntimeDirectory = "cloudflared-tunnel-%{tunnel_name}",
                        RuntimeDirectoryMode = "0400",
                        LoadCredential = load_credentials,
                        Environment = env_list,
                        ExecStart = exec_start,
                        Restart = "on-failure",
                        RestartSec = "5s",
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
                        RestrictSUIDSGID = "true",
                        RestrictNamespaces = "true",
                        RestrictRealtime = "true",
                        LockPersonality = "true",
                        CapabilityBoundingSet = "",
                        AmbientCapabilities = "",
                        RestrictAddressFamilies = ["AF_INET", "AF_INET6", "AF_UNIX"],
                        SystemCallArchitectures = "native",
                      },
                    },
                    wanted_by = ["multi-user.target"],
                  },
                  "%{target_unit_name}" = {
                    sections = {
                      Unit = {
                        Description = "Cloudflare tunnel '%{tunnel_name}' target",
                        Requires = [service_unit_name],
                        After = [service_unit_name],
                        StopWhenUnneeded = "true",
                      },
                    },
                    wanted_by = [],
                  },
                }
                & setup_units,
              unit_aliases = aliases,
              # Outbound-only QUIC/HTTP2 tunnel to Cloudflare edge; zero inbound ports.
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
        cloudflared = "/nix/store/00000000000000000000000000000000-cloudflared",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        curl = "/nix/store/00000000000000000000000000000000-curl",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        openssl = "/nix/store/00000000000000000000000000000000-openssl",
      }
      in
      let run_output = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "cloudflare-tunnel",
              role_name = 'host,
              instance_name = "cloudflare-tunnel",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let aspen1_out = run_output "aspen1" { tunnel_name = "aspen1-services" } in
      let aspen1 = aspen1_out.host | onix.host.HostOutput in
      let with_setup_out =
        run_output
          "aspen1"
          {
            tunnel_name = "aspen1-services",
            setup_enable | force = true,
            api_token_file = "/run/artifacts/cloudflare-cloudflare-brittonr/api_token",
          }
      in
      let with_setup = with_setup_out.host | onix.host.HostOutput in
      let token_mode_out =
        run_output
          "aspen1"
          {
            tunnel_name = "aspen1-token",
            token_file = "/run/artifacts/cloudflared/tunnel.token",
            ingress | force = {
              "vault.onix.computer" = {
                service = "http://127.0.0.1:8222",
                origin_request = { noTLSVerify = false },
              },
              "auth.onix.computer" = "http://127.0.0.1:9081",
            },
          }
      in
      let token_mode = token_mode_out.host | onix.host.HostOutput in
      let unit = aspen1.units."cloudflared-tunnel-aspen1-services.service" in
      let svc = unit.sections.Service in
      let cfg_parsed = std.deserialize 'Yaml aspen1.files."cloudflared/aspen1-services.yaml".text in
      let last_rule = std.array.last cfg_parsed.ingress in
      let token_svc = token_mode.units."cloudflared-tunnel-aspen1-token.service".sections.Service in
      let setup_unit = with_setup.units."cloudflare-tunnel-setup-aspen1-services.service" in
      let setup_nu = with_setup.files."cloudflared/aspen1-services-setup.nu".text in
      let plain_cfg = {
        tunnel_name = "aspen1-services",
        ingress = default_ingress,
        default_service = "http_status:404",
        edge_ip_version = "4",
        protocol = "auto",
        warp_routing_enable = false,
        origin_request = {},
        alias_default_unit = true,
        setup_enable = false,
      }
      in
      [
        # Positive: unit, target, alias, hardening, LoadCredential
        std.record.has_field "cloudflared-tunnel-aspen1-services.service" aspen1.units,
        std.record.has_field "cloudflared-tunnel-aspen1-services.target" aspen1.units,
        aspen1.unit_aliases."cloudflared.service" == "cloudflared-tunnel-aspen1-services.service",
        unit.wanted_by == ["multi-user.target"],
        svc.DynamicUser == "true",
        svc.NoNewPrivileges == "true",
        svc.ProtectSystem == "strict",
        svc.ProtectHome == "true",
        svc.PrivateTmp == "true",
        svc.LoadCredential == ["credentials.json:/var/lib/cloudflared/aspen1-services.json"],
        std.string.contains "--config /etc/cloudflared/aspen1-services.yaml --no-autoupdate run" svc.ExecStart,
        aspen1.tmpfiles == ["d /var/lib/cloudflared 0700 root root -"],
        aspen1.firewall.allowed_tcp_ports == [],
        aspen1.firewall.allowed_udp_ports == [],

        # Positive: YAML ingress config matches aspen1-services + catch-all 404
        cfg_parsed.tunnel == "aspen1-services",
        cfg_parsed."credentials-file" == "/run/credentials/cloudflared-tunnel-aspen1-services.service/credentials.json",
        std.array.length cfg_parsed.ingress == 7,
        last_rule.service == "http_status:404",
        !(std.record.has_field "hostname" last_rule),
        std.array.any (fun r => std.record.has_field "hostname" r && r.hostname == "git.onix.computer" && r.service == "http://127.0.0.1:8080") cfg_parsed.ingress,
        std.array.any (fun r => std.record.has_field "hostname" r && r.hostname == "onix.computer" && r.service == "http://127.0.0.1:8008") cfg_parsed.ingress,
        std.array.any (fun r => std.record.has_field "hostname" r && r.hostname == "matrix.onix.computer" && r.service == "http://127.0.0.1:8008") cfg_parsed.ingress,
        std.array.any (fun r => std.record.has_field "hostname" r && r.hostname == "vault.robitzs.ch" && r.service == "http://127.0.0.1:8222") cfg_parsed.ingress,
        std.array.any (fun r => std.record.has_field "hostname" r && r.hostname == "buildbot.blr.dev" && r.service == "http://127.0.0.1:8010") cfg_parsed.ingress,

        # Positive: token_file mode with structured originRequest rule
        credentials.assert_no_dangling_credentials aspen1_out,
        credentials.assert_no_dangling_credentials with_setup_out,
        credentials.assert_no_dangling_credentials token_mode_out,
        token_svc.LoadCredential == ["tunnel-token:/run/artifacts/cloudflared/tunnel.token"],
        std.string.contains "--token-file %d/tunnel-token" token_svc.ExecStart,
        std.string.contains "vault.onix.computer" token_mode.files."cloudflared/aspen1-token.yaml".text,
        std.string.contains "noTLSVerify: false" token_mode.files."cloudflared/aspen1-token.yaml".text,

        # Positive: optional pure-Nushell setup service (zero bash/sh)
        std.record.has_field "cloudflare-tunnel-setup-aspen1-services.service" with_setup.units,
        setup_unit.sections.Service.Type == "oneshot",
        setup_unit.sections.Service.LoadCredential == ["api_token:/run/artifacts/cloudflare-cloudflare-brittonr/api_token"],
        std.array.elem "cloudflare-tunnel-setup-aspen1-services.service" with_setup.units."cloudflared-tunnel-aspen1-services.service".sections.Unit.After,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" setup_nu,
        !(std.string.contains "/bin/bash" setup_nu),
        !(std.string.contains "/bin/sh" setup_nu),

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { api_token = "cf-inline-secret" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { tunnel_token = "inline-token" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { tunnel_secret = "inline-secret" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { credentials_file = "/nix/store/aaaa-creds.json" }) "aspen1")
          "non-store path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { token_file = "/nix/store/aaaa-token" }) "aspen1")
          "non-store path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { credentials_file = "/var/lib/cloudflared/a.json", token_file = "/run/artifacts/t" }) "aspen1")
          "mutually exclusive",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { setup_enable | force = true }) "aspen1")
          "requires api_token_file",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { ingress | force = {} }) "aspen1")
          "at least one ingress hostname",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { ingress | force = { "not a host!" = "http://localhost:80" } }) "aspen1")
          "invalid ingress hostname",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { protocol | force = "ftp" }) "aspen1")
          "auto, http2, quic",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { token_file = "/run/secrets/vars/cloudflared/tunnel.token" }) "aspen1")
          "/run/secrets",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
