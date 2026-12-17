# Native Zero-Nix OnixOS `systemd-host` Unified Kiln Factory Service.
#
# Parity target: modules/kiln-factory/default.nix
#
# Provides:
#   - Declarative `/etc/kiln-factory/workspace.json` (`kiln.factory-workspace.v1`)
#   - `kiln-mantle-bundle-seed.service`: atomic pure-Nushell Mantle bundle seeder
#     for `kiln-web-service` and `kiln-fleet` (`/var/lib/kiln-mantle/bundles/<name>/current`)
#     preserving hot-shipped bundles when `.onixos-pin` is unchanged
#   - `kiln-web-service.service`: hardened `Type=notify` Kiln Factory OS console
#     & CI control plane
#   - `kiln-factory-dns.{service,timer}`: pure-Nushell Cloudflare DNS-only tailnet
#     A record publisher (`kiln.blr.dev` -> `100.110.43.11`) via `LoadCredential`
#   - `/etc/kiln-factory/bin/smoke.nu`: pure-Nushell host smoke verifier
#   - `/etc/sudoers.d/kiln-factory`: narrow NOPASSWD restart rules for `kiln ship`
#   - `/etc/traefik/dynamic/kiln-factory.yaml`: Traefik TCP router (`HostSNI` +
#     TLS 1.3 ALPN `http/1.1` + ProxyProtocol v2 -> `127.0.0.1:19443`)
#
# Note: `kiln-web-proxy-auth` and `kiln-tailnet-proxy` were retired in Wave 9
# (`cutover-fleet-to-iroh-transport`) and are intentionally omitted.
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
  let is_ipv4 = fun v =>
    std.is_string v
    && std.string.is_match "^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$" v
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let SafeHostname = std.contract.from_predicate is_safe_hostname in
  let Ipv4 = std.contract.from_predicate is_ipv4 in

  let _validate_settings_impl = fun cfg =>
    if !(is_safe_hostname cfg.public_domain) then
      'Error { message = "kiln-factory: public_domain must be a valid DNS hostname" }
    else if !(is_safe_hostname cfg.dns_zone) then
      'Error { message = "kiln-factory: dns_zone must be a valid DNS zone" }
    else if !(is_ipv4 cfg.tailnet_ipv4) then
      'Error { message = "kiln-factory: tailnet_ipv4 must be a valid IPv4 address" }
    else if cfg.traefik_upstream_port < 1 || cfg.traefik_upstream_port > 65535 then
      'Error { message = "kiln-factory: traefik_upstream_port must be in 1..=65535" }
    else if cfg.fleet_loopback_port < 1 || cfg.fleet_loopback_port > 65535 then
      'Error { message = "kiln-factory: fleet_loopback_port must be in 1..=65535" }
    else if cfg.smoke_curl_timeout_seconds < 1 then
      'Error { message = "kiln-factory: smoke_curl_timeout_seconds must be positive" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/kiln-factory",
        description = "Zero-Nix native OnixOS unified Kiln Factory OS web console, atomic Mantle bundle seeder, Cloudflare tailnet DNS publisher, and Traefik TCP router.",
        categories = ["fleet", "kiln", "web", "ci"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host units, pure Nushell helpers, Traefik dynamic fragment, and sudoers.d drop-in for Kiln Factory.",
          },
        ],
      },
      packages = [
        "bubblewrap",
        "coreutils",
        "curl",
        "git",
        "jujutsu",
        "kiln",
        "kiln-branchfs-fuse",
        "kiln-fleet",
        "kiln-web-service",
        "mantle-bin",
        "nushell",
        "openssh",
        "openssl",
        "systemd",
        "util-linux-bin=util-linux.bin",
      ],
      roles.host =
        {
          owner_user
            | doc "Account owning kiln-web-service and Mantle hot-shipped bundles."
            | onix.UnixName
            | default
            = "brittonr",
          owner_group
            | doc "Primary group for owner_user."
            | onix.UnixName
            | default
            = "brittonr",
          owner_home
            | doc "Home directory for owner_user."
            | AbsolutePath
            | default
            = "/home/brittonr",
          fleet_service_user
            | doc "Kiln fleet coordinator system user (granted as SupplementaryGroup to kiln-web-service for read-only ledger access)."
            | onix.UnixName
            | default
            = "kiln-fleet",
          config_dir
            | doc "Directory holding reviewed Kiln Factory JSON config files (service.json, access.json, etc.)."
            | AbsolutePath
            | default
            = "/home/brittonr/.config/kiln/web-service",
          work_dir
            | doc "Working directory for kiln-web-service."
            | AbsolutePath
            | default
            = "/home/brittonr/git/.kiln-web-service",
          implementation_db
            | doc "Shared Kiln Fleet implementation ledger SQLite database path."
            | AbsolutePath
            | default
            = "/var/lib/kiln-fleet/implementation.sqlite",
          mantle_root
            | doc "Root directory for Mantle store, bundles, and state."
            | AbsolutePath
            | default
            = "/var/lib/kiln-mantle",
          mantle_builders_file
            | doc "Path to declarative Mantle remote builders JSON."
            | AbsolutePath
            | default
            = "/etc/kiln/mantle-builders.json",
          mantle_projects_file
            | doc "Path to declarative Mantle projects JSON."
            | AbsolutePath
            | default
            = "/etc/kiln/mantle-projects.json",
          mantle_rust_cache_socket
            | doc "AF_UNIX socket path for mantle-rust-cache daemon."
            | AbsolutePath
            | default
            = "/run/mantle-rust-cache/daemon.sock",
          mantle_canary_plan
            | doc "Optional path to Mantle canary Nickel plan verified by smoke.nu."
            | String
            | default
            = "",
          public_domain
            | doc "Tailnet-only DNS hostname routed by Traefik to Kiln Factory."
            | SafeHostname
            | default
            = "kiln.blr.dev",
          dns_zone
            | doc "Cloudflare DNS zone owning public_domain."
            | SafeHostname
            | default
            = "blr.dev",
          tailnet_ipv4
            | doc "Tailscale IPv4 address published as DNS-only A record for public_domain."
            | Ipv4
            | default
            = "100.110.43.11",
          traefik_upstream_port
            | doc "Loopback TCP upstream port forwarded by Traefik with ProxyProtocol v2."
            | onix.Port
            | default
            = 19443,
          fleet_loopback_port
            | doc "Loopback HTTP port for kiln-fleet health/claims smoke verification."
            | onix.Port
            | default
            = 8095,
          enable_dns_publisher
            | doc "Enable periodic Cloudflare DNS-only tailnet A record publisher (kiln-factory-dns)."
            | Bool
            | default
            = true,
          dns_calendar
            | doc "systemd OnCalendar schedule for kiln-factory-dns.timer."
            | onix.NonEmptyString
            | default
            = "hourly",
          smoke_curl_timeout_seconds
            | doc "HTTP timeout in seconds for kiln-factory smoke verification."
            | onix.PositiveInteger
            | default
            = 10,
          memory_max
            | doc "systemd MemoryMax cap for kiln-web-service."
            | onix.NonEmptyString
            | default
            = "1G",
          cpu_quota
            | doc "systemd CPUQuota cap for kiln-web-service."
            | onix.NonEmptyString
            | default
            = "200%",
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
          cloudflare_token_path
            | doc "Cloudflare API token secret path (used in 'artifact mode or local override)."
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/kiln-factory/credentials/cloudflare_token",
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let host_name = args.machine_name in
      let mantle_store_dir = "%{cfg.mantle_root}/store" in
      let mantle_bundles_dir = "%{cfg.mantle_root}/bundles" in
      let mantle_state_dir = "%{cfg.mantle_root}/state" in
      let dns_comment = "Managed by kiln-factory-dns on %{host_name} (onix-core onixos/services/kiln-factory.ncl)" in

      let workspace_json =
        std.serialize 'Json {
          schema = "kiln.factory-workspace.v1",
          profile = "%{cfg.config_dir}/service.json",
          access = "%{cfg.config_dir}/access.json",
          sources = "%{cfg.config_dir}/sources.json",
          fleet = "%{cfg.config_dir}/fleet.json",
          ci = {
            automation = "%{cfg.config_dir}/automation.json",
          },
          review = {
            reviews = "%{cfg.config_dir}/reviews.json",
            code_review = "%{cfg.config_dir}/code-review.json",
            work = "%{cfg.config_dir}/work.json",
            cobs = "%{cfg.config_dir}/cobs.json",
          },
          observations = {
            implementation_work = cfg.implementation_db,
          },
        }
      in

      let traefik_dynamic_yaml =
        std.serialize 'Yaml {
          tls = {
            options = {
              kiln-http11 = {
                minVersion = "VersionTLS13",
                alpnProtocols = ["http/1.1"],
              },
            },
          },
          tcp = {
            routers = {
              kiln-factory = {
                entryPoints = ["websecure"],
                rule = "HostSNI(`%{cfg.public_domain}`)",
                service = "kiln-factory",
                tls = {
                  certResolver = "letsencrypt",
                  options = "kiln-http11",
                },
              },
            },
            services = {
              kiln-factory = {
                loadBalancer = {
                  proxyProtocol = { version = 2 },
                  servers = [
                    { address = "127.0.0.1:%{std.to_string cfg.traefik_upstream_port}" },
                  ],
                },
              },
            },
          },
        }
      in

      let bundle_seed_nu = m%"
        #!%{p.nushell}/bin/nu
        # Seed atomic Mantle active-bundle symlinks from the pinned package store paths.
        # Preserves newer hot-shipped bundles across unrelated switches whenever `.onixos-pin`
        # still matches, and advances atomically when the pinned package store path updates.
        let owner = %{nu_quote cfg.owner_user}
        let group = %{nu_quote cfg.owner_group}
        let owner_spec = $"($owner):($group)"
        let bundles_dir = %{nu_quote mantle_bundles_dir}

        for dir in [%{nu_quote cfg.mantle_root}, %{nu_quote mantle_store_dir}, $bundles_dir, %{nu_quote mantle_state_dir}] {
          ^%{p.coreutils}/bin/install -d -m 0755 -o $owner -g $group $dir
          ^%{p.coreutils}/bin/chmod 0755 $dir
        }

        def seed_bundle [name: string, target: string] {
          let dir = ($bundles_dir | path join $name)
          let cur = ($dir | path join "current")
          let pin = ($dir | path join ".onixos-pin")
          ^%{p.coreutils}/bin/install -d -m 0755 -o $owner -g $group $dir
          ^%{p.coreutils}/bin/chmod 0755 $dir

          let prev_pin = if ($pin | path exists) {
            try { open --raw $pin | str trim } catch { "" }
          } else {
            ""
          }

          if (not ($cur | path exists)) or ($prev_pin != $target) {
            let pid = ($nu.pid | into string)
            let tmp_link = ($dir | path join $".current.tmp.($pid)")
            let tmp_pin = ($dir | path join $".onixos-pin.tmp.($pid)")
            ^%{p.coreutils}/bin/ln -sfn $target $tmp_link
            ^%{p.coreutils}/bin/chown -h $owner_spec $tmp_link
            ^%{p.coreutils}/bin/mv -Tf $tmp_link $cur
            $"($target)\n" | save -f $tmp_pin
            ^%{p.coreutils}/bin/chown $owner_spec $tmp_pin
            ^%{p.coreutils}/bin/chmod 0644 $tmp_pin
            ^%{p.coreutils}/bin/mv -f $tmp_pin $pin
          } else {
            ^%{p.coreutils}/bin/chown -h $owner_spec $cur | complete | ignore
          }
        }

        seed_bundle "kiln-web-service" %{nu_quote p."kiln-web-service"}
        seed_bundle "kiln-fleet" %{nu_quote p."kiln-fleet"}
      "% in

      let publish_dns_nu = m%"
        #!%{p.nushell}/bin/nu
        let cred_dir = ($env.CREDENTIALS_DIRECTORY? | default "")
        let token_file = if ($cred_dir | is-not-empty) and (($cred_dir | path join "cloudflare_token") | path exists) {
          $cred_dir | path join "cloudflare_token"
        } else {
          %{nu_quote cfg.cloudflare_token_path}
        }
        let token = (open --raw $token_file | str trim)
        if ($token | is-empty) {
          print -e "kiln-factory-dns: empty cloudflare_token credential"
          exit 1
        }

        def cf [method: string, path: string, body?: string] {
          let base_args = [
            "--silent", "--show-error", "--request", $method,
            "--header", $"Authorization: Bearer ($token)",
            "--header", "Content-Type: application/json",
          ]
          let req_args = if ($body != null) and ($body | is-not-empty) {
            $base_args | append ["--data", $body]
          } else {
            $base_args
          }
          let resp = (^%{p.curl}/bin/curl ...$req_args $"https://api.cloudflare.com/client/v4/($path)" | from json)
          if ($resp | get -o success | default false) != true {
            let errs = ($resp | get -o errors | default [] | to json -r)
            print -e $"kiln-factory-dns: ($method) ($path) failed: ($errs)"
            exit 1
          }
          $resp
        }

        let zones = (cf "GET" %{nu_quote "zones?name=%{cfg.dns_zone}"} | get -o result | default [])
        if ($zones | is-empty) {
          print -e "kiln-factory-dns: Cloudflare zone %{cfg.dns_zone} not found"
          exit 1
        }
        let zone_id = ($zones | first | get id)

        let records = (cf "GET" $"zones/($zone_id)/dns_records?type=A&name=%{cfg.public_domain}" | get -o result | default [])
        let payload = ({
          type: "A",
          name: %{nu_quote cfg.public_domain},
          content: %{nu_quote cfg.tailnet_ipv4},
          ttl: 1,
          proxied: false,
          comment: %{nu_quote dns_comment},
        } | to json -r)

        if ($records | is-empty) {
          cf "POST" $"zones/($zone_id)/dns_records" $payload | ignore
          print "created A %{cfg.public_domain} -> %{cfg.tailnet_ipv4}"
        } else {
          let first_rec = ($records | first)
          let first_id = ($first_rec | get id)
          let first_content = ($first_rec | get -o content | default "")
          let first_proxied = ($first_rec | get -o proxied | default false)
          if ($first_content != %{nu_quote cfg.tailnet_ipv4}) or ($first_proxied != false) {
            cf "PUT" $"zones/($zone_id)/dns_records/($first_id)" $payload | ignore
            print "updated A %{cfg.public_domain} -> %{cfg.tailnet_ipv4}"
          }
          for extra in ($records | skip 1) {
            let extra_id = ($extra | get id)
            cf "DELETE" $"zones/($zone_id)/dns_records/($extra_id)" | ignore
            print $"deleted duplicate A %{cfg.public_domain} (($extra_id))"
          }
        }
      "% in

      let curl_http_code_fmt = "%" ++ "{http_code}" in
      let smoke_nu = m%"
        #!%{p.nushell}/bin/nu
        let units = ["kiln-fleet.service", "kiln-web-service.service"]
        for unit in $units {
          let res = (^%{p.systemd}/bin/systemctl is-active $unit | complete)
          let state = ($res.stdout | str trim)
          if $state != "active" {
            print -e $"FAIL unit ($unit) is ($state)"
            exit 1
          }
          print $"OK   unit ($unit) active"
        }

        ^%{p.kiln}/bin/kiln doctor --config /etc/kiln-factory/workspace.json

        let uid = ((^%{p.coreutils}/bin/id -u | str trim) | into int)
        let doctor_args = [
          "mantle", "doctor",
          "--mantle", %{nu_quote "%{p."mantle-bin"}/bin/mantle"},
          "--bwrap", %{nu_quote "%{p.bubblewrap}/bin/bwrap"},
          "--store", %{nu_quote mantle_store_dir},
          "--state-dir", %{nu_quote mantle_state_dir},
        ]
        if $uid == 0 {
          ^%{p."util-linux-bin"}/bin/runuser -u %{cfg.owner_user} -- %{p.kiln}/bin/kiln ...$doctor_args
        } else {
          ^%{p.kiln}/bin/kiln ...$doctor_args
        }
        print "OK   mantle host doctor (%{mantle_store_dir})"

        let canary_plan = %{nu_quote cfg.mantle_canary_plan}
        if ($canary_plan | is-not-empty) and ($canary_plan | path exists) {
          let smoke_root = (^%{p.coreutils}/bin/mktemp -d /tmp/kiln-factory-mantle-smoke.XXXXXX | str trim)
          try {
            mkdir ($smoke_root | path join "store")
            mkdir ($smoke_root | path join "state")
            if $uid == 0 {
              ^%{p.coreutils}/bin/chown -R %{nu_quote "%{cfg.owner_user}:%{cfg.owner_group}"} $smoke_root
            }
            let build_args = [
              "mantle", "build",
              "--plan", $canary_plan,
              "--mantle", %{nu_quote "%{p."mantle-bin"}/bin/mantle"},
              "--bwrap", %{nu_quote "%{p.bubblewrap}/bin/bwrap"},
              "--store", ($smoke_root | path join "store"),
              "--state-dir", ($smoke_root | path join "state"),
              "--json",
            ]
            let b1_raw = if $uid == 0 {
              ^%{p."util-linux-bin"}/bin/runuser -u %{cfg.owner_user} -- %{p.kiln}/bin/kiln ...$build_args
            } else {
              ^%{p.kiln}/bin/kiln ...$build_args
            }
            let b2_raw = if $uid == 0 {
              ^%{p."util-linux-bin"}/bin/runuser -u %{cfg.owner_user} -- %{p.kiln}/bin/kiln ...$build_args
            } else {
              ^%{p.kiln}/bin/kiln ...$build_args
            }
            let b1 = ($b1_raw | from json)
            let b2 = ($b2_raw | from json)
            if $"($b1.outcome):($b1.cache)" != "success:miss" {
              print -e $"FAIL mantle canary build 1 unexpected: ($b1_raw)"
              exit 1
            }
            if $"($b2.outcome):($b2.cache)" != "success:local_hit" {
              print -e $"FAIL mantle canary build 2 unexpected: ($b2_raw)"
              exit 1
            }
            let nar_sha = ($b2 | get products | first | get nar_sha256)
            print $"OK   mantle canary build (miss -> local_hit, nar_sha256=($nar_sha))"
          } catch {|err|
            rm -rf $smoke_root
            error make { msg: $err.msg }
          }
          rm -rf $smoke_root
        }

        let claims_url = %{nu_quote "http://127.0.0.1:%{std.to_string cfg.fleet_loopback_port}/v1/claims"}
        let code = (^%{p.curl}/bin/curl --location --silent --show-error --output /dev/null --write-out %{nu_quote curl_http_code_fmt} --max-time %{std.to_string cfg.smoke_curl_timeout_seconds} $claims_url | str trim)
        if $code != "200" {
          print -e $"FAIL fleet-claims (($claims_url)) -> HTTP ($code)"
          exit 1
        }
        print $"OK   fleet-claims (($claims_url)) -> HTTP ($code)"
        print "ALL KILN FACTORY CHECKS PASSED"
      "% in

      let sudoers_rules = m%"
        # Managed by OnixOS (kiln-factory): narrow hot-shipped restart rules for kiln ship.
        %{cfg.owner_user} ALL=(root) NOPASSWD: %{p.systemd}/bin/systemctl restart kiln-web-service.service
        %{cfg.owner_user} ALL=(root) NOPASSWD: %{p.systemd}/bin/systemctl restart kiln-fleet.service
        %{cfg.owner_user} ALL=(root) NOPASSWD: /run/current-system/sw/bin/systemctl restart kiln-web-service.service
        %{cfg.owner_user} ALL=(root) NOPASSWD: /run/current-system/sw/bin/systemctl restart kiln-fleet.service
      "% in

      let cf_cred_directive =
        (credentials.bind_credential cfg.credentials_mode cfg.credentials_socket "cloudflare_token" cfg.cloudflare_token_path).directive
      in
      let dns_ordering =
        credentials.socket_unit_ordering cfg.credentials_mode ["network-online.target"] ["network-online.target"]
      in
      let dns_units =
        if cfg.enable_dns_publisher then
          {
            "kiln-factory-dns.service" = {
              sections = {
                Unit =
                  {
                    Description = "Publish DNS-only tailnet A record for %{cfg.public_domain}",
                  }
                  & dns_ordering,
                Service = {
                  Type = "oneshot",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-factory/bin/publish-dns.nu",
                  LoadCredential = [cf_cred_directive],
                  Restart = "on-failure",
                  RestartSec = "1min",
                  PrivateTmp = "true",
                  ProtectSystem = "strict",
                  ProtectHome = "true",
                  NoNewPrivileges = "true",
                },
              },
              wanted_by = ["multi-user.target"],
            },
            "kiln-factory-dns.timer" = {
              sections = {
                Unit = {
                  Description = "Periodically publish DNS-only tailnet A record for %{cfg.public_domain}",
                },
                Timer = {
                  OnCalendar = cfg.dns_calendar,
                  Persistent = "true",
                },
              },
              wanted_by = ["timers.target"],
            },
          }
        else
          {}
      in

      let web_env =
        [
          "HOME=%{cfg.owner_home}",
          "KILN_MANTLE_STORE=%{mantle_store_dir}",
          "KILN_MANTLE_STATE=%{mantle_state_dir}",
          "KILN_MANTLE_BUILDERS_FILE=%{cfg.mantle_builders_file}",
          "KILN_MANTLE_PROJECTS_FILE=%{cfg.mantle_projects_file}",
          "KILN_MANTLE_RUST_CACHE_SOCKET=%{cfg.mantle_rust_cache_socket}",
          "PATH=%{p.bubblewrap}/bin:%{p.coreutils}/bin:%{p.git}/bin:%{p.jujutsu}/bin:%{p.openssh}/bin:%{p.openssl}/bin:%{p."mantle-bin"}/bin:/run/current-system/sw/bin",
        ]
        @ (if cfg.mantle_canary_plan != "" then ["KILN_MANTLE_CANARY_PLAN=%{cfg.mantle_canary_plan}"] else [])
      in

      let artifact_specs =
        if cfg.enable_dns_publisher then
          [{ path = cfg.cloudflare_token_path, secret = true }]
        else
          []
      in

      {
        output =
          {
            host = {
              packages = [
                p.kiln,
                p."kiln-branchfs-fuse",
                p."mantle-bin",
                p.nushell,
              ],
              tmpfiles = [
                "d %{cfg.mantle_root} 0755 %{cfg.owner_user} %{cfg.owner_group} -",
                "d %{mantle_store_dir} 0755 %{cfg.owner_user} %{cfg.owner_group} -",
                "d %{mantle_bundles_dir} 0755 %{cfg.owner_user} %{cfg.owner_group} -",
                "d %{mantle_state_dir} 0755 %{cfg.owner_user} %{cfg.owner_group} -",
                "d %{mantle_bundles_dir}/kiln-web-service 0755 %{cfg.owner_user} %{cfg.owner_group} -",
                "d %{mantle_bundles_dir}/kiln-fleet 0755 %{cfg.owner_user} %{cfg.owner_group} -",
              ],
              files = {
                "kiln-factory/workspace.json".text = workspace_json,
                "kiln-factory/bin/bundle-seed.nu" = { text = bundle_seed_nu, mode = "0755" },
                "kiln-factory/bin/publish-dns.nu" = { text = publish_dns_nu, mode = "0755" },
                "kiln-factory/bin/smoke.nu" = { text = smoke_nu, mode = "0755" },
                "traefik/dynamic/kiln-factory.yaml".text = traefik_dynamic_yaml,
                "sudoers.d/kiln-factory" = {
                  text = sudoers_rules,
                  mode = "0440",
                  user = "root",
                  group = "root",
                },
              },
              units =
                {
                  "kiln-mantle-bundle-seed.service" = {
                    sections = {
                      Unit = {
                        Description = "Seed atomic Mantle active-bundle symlinks for Kiln Factory",
                        After = "local-fs.target systemd-tmpfiles-setup.service",
                        Before = ["kiln-web-service.service", "kiln-fleet.service"],
                      },
                      Service = {
                        Type = "oneshot",
                        RemainAfterExit = "yes",
                        ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/kiln-factory/bin/bundle-seed.nu",
                      },
                    },
                    wanted_by = ["multi-user.target"],
                  },
                  "kiln-web-service.service" = {
                    sections = {
                      Unit = {
                        Description = "Kiln Factory OS web console and CI control plane",
                        After = ["network-online.target", "kiln-fleet.service", "kiln-mantle-bundle-seed.service"],
                        Wants = ["network-online.target", "kiln-fleet.service", "kiln-mantle-bundle-seed.service"],
                        ConditionPathExists = "%{cfg.config_dir}/service.json",
                        StartLimitIntervalSec = "60",
                        StartLimitBurst = "3",
                      },
                      Service = {
                        Type = "notify",
                        NotifyAccess = "main",
                        User = cfg.owner_user,
                        Group = cfg.owner_group,
                        SupplementaryGroups = [cfg.fleet_service_user],
                        WorkingDirectory = cfg.work_dir,
                        Environment = web_env,
                        ExecStartPre = "%{mantle_bundles_dir}/kiln-web-service/current/bin/kiln-web-service check --config /etc/kiln-factory/workspace.json",
                        ExecStart = "%{mantle_bundles_dir}/kiln-web-service/current/bin/kiln-web-service serve --config /etc/kiln-factory/workspace.json",
                        Restart = "on-failure",
                        RestartSec = "5",
                        TimeoutStartSec = "60",
                        TimeoutStopSec = "30",
                        KillSignal = "SIGTERM",
                        KillMode = "control-group",
                        UMask = "0077",
                        NoNewPrivileges = "true",
                        RestrictSUIDSGID = "true",
                        LockPersonality = "true",
                        RestrictAddressFamilies = ["AF_UNIX", "AF_INET", "AF_INET6"],
                        LimitNOFILE = "1024",
                        TasksMax = "128",
                        MemoryMax = cfg.memory_max,
                        CPUQuota = cfg.cpu_quota,
                      },
                    },
                    wanted_by = ["multi-user.target"],
                  },
                }
                & dns_units,
            },
          }
          & credentials.output_artifacts_for_mode cfg.credentials_mode onix artifact_specs,
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        bubblewrap = "/nix/store/00000000000000000000000000000000-bubblewrap",
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        curl = "/nix/store/00000000000000000000000000000000-curl",
        git = "/nix/store/00000000000000000000000000000000-git",
        jujutsu = "/nix/store/00000000000000000000000000000000-jujutsu",
        kiln = "/nix/store/00000000000000000000000000000000-kiln",
        "kiln-branchfs-fuse" = "/nix/store/00000000000000000000000000000000-kiln-branchfs-fuse",
        "kiln-fleet" = "/nix/store/00000000000000000000000000000000-kiln-fleet",
        "kiln-web-service" = "/nix/store/00000000000000000000000000000000-kiln-web-service",
        "mantle-bin" = "/nix/store/00000000000000000000000000000000-mantle-bin",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        openssh = "/nix/store/00000000000000000000000000000000-openssh",
        openssl = "/nix/store/00000000000000000000000000000000-openssl",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
        "util-linux-bin" = "/nix/store/00000000000000000000000000000000-util-linux-bin",
      }
      in
      let sample_out =
        (
          impl (
            onix.testing.mock_args {
              service = "kiln-factory",
              role_name = 'host,
              instance_name = "kiln-factory",
              machine_name = "britton-desktop",
              settings = defaults,
              packages = mock_packages,
            }
          )
        ).output
      in
      let sample = sample_out.host | onix.host.HostOutput in
      let web_svc = sample.units."kiln-web-service.service".sections.Service in
      let dns_svc = sample.units."kiln-factory-dns.service".sections.Service in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # JSON-serializable defaults & strict zero-Nix / zero-Clan-vars invariants
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials sample_out,
        credentials.assert_zero_clan_vars sample_out,
        !(std.record.has_field "artifacts" sample_out),

        # Workspace manifest & Traefik dynamic fragment
        std.string.contains "kiln.factory-workspace.v1" sample.files."kiln-factory/workspace.json".text,
        std.string.contains "HostSNI(`kiln.blr.dev`)" sample.files."traefik/dynamic/kiln-factory.yaml".text,
        std.string.contains "127.0.0.1:19443" sample.files."traefik/dynamic/kiln-factory.yaml".text,

        # Atomic Mantle bundle seeder + kiln-web-service hardening
        std.string.contains "nu --no-config-file /etc/kiln-factory/bin/bundle-seed.nu" sample.units."kiln-mantle-bundle-seed.service".sections.Service.ExecStart,
        web_svc.Type == "notify",
        web_svc.User == "brittonr",
        web_svc.SupplementaryGroups == ["kiln-fleet"],
        web_svc.MemoryMax == "1G",
        web_svc.CPUQuota == "200%",
        std.string.contains "kiln-web-service serve --config /etc/kiln-factory/workspace.json" web_svc.ExecStart,

        # DNS publisher bound via onix-creds-agent socket + retired proxies omitted
        dns_svc.LoadCredential == ["cloudflare_token:/run/onix-creds/socket"],
        std.array.elem "onix-creds-agent.socket" sample.units."kiln-factory-dns.service".sections.Unit.After,
        sample.units."kiln-factory-dns.timer".wanted_by == ["timers.target"],
        !(std.record.has_field "kiln-web-proxy-auth.service" sample.units),
        !(std.record.has_field "kiln-tailnet-proxy.service" sample.units),
        sample.files."sudoers.d/kiln-factory".mode == "0440",

        # Negative contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { tailnet_ipv4 | force = "not-an-ip" }))
          "tailnet_ipv4 must be a valid IPv4",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { public_domain | force = "" }))
          "public_domain must be a valid DNS hostname",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
