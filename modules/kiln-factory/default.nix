# Unified NixOS module for the Kiln AI Software Factory web console,
# Tailscale peer-identity proxy, and disposable website exploration service on
# britton-desktop.
#
# Replaces the hand-rolled user systemd units under ~/.config/systemd/user/ and
# ~/.nix-profile / ~/.local/state/nix/profiles drift so that kiln-fleet,
# kiln-web-service, kiln-web-proxy-auth, kiln-tailnet-proxy, and
# kiln-website-exploration all advance atomically from the single pinned
# `inputs.kiln-fleet` flake revision.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  fleet = import ../kiln-fleet/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  json = pkgs.formats.json { };

  kilnPackages = inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system};
  kilnCli = kilnPackages.kiln;
  kilnFleet = kilnPackages.kiln-fleet;
  kilnWebService = kilnPackages.web-service;
  kilnExploration = kilnPackages.website-exploration;
  kilnBranchFsFuse = kilnPackages.kiln-branchfs-fuse;
  mantlePkg = inputs.mantle.packages.${pkgs.stdenv.hostPlatform.system}.mantle-bin;
  mantleCanaryPlan = "${inputs.kiln-fleet}/config/mantle-canary.ncl";
  mantleRoot = "/var/lib/kiln-mantle";
  mantleStoreDir = "${mantleRoot}/store";
  mantleBundlesDir = "${mantleRoot}/bundles";
  mantleStateDir = "${mantleRoot}/state";
  mantleBuildersFile = "/etc/kiln/mantle-builders.json";
  mantleProjectsFile = "/etc/kiln/mantle-projects.json";
  mantleRustCacheSocket = "/run/mantle-rust-cache/daemon.sock";
  cockpitWebPkg = inputs.kiln-cockpit-gui.packages.${pkgs.stdenv.hostPlatform.system}.web;

  ownerUser = fleet.user;
  ownerGroup = config.users.users.${ownerUser}.group;
  ownerHome = config.users.users.${ownerUser}.home;

  hostName = "${fleet.coordinator}.bison-tailor.ts.net";
  publicDomain = "kiln.blr.dev";
  dnsZone = "blr.dev";
  tailnetIpv4 = fleet.coordinatorAddress;
  tailnetIpv6 = "fd7a:115c:a1e0::c401:2b0c";
  loopback = "127.0.0.1";

  consolePort = 9443;
  explorationPort = 9444;
  proxyAuthPort = 8099;
  explorationUpstreamPort = 18787;
  traefikUpstreamPort = 19443;
  cloudflareTokenFile =
    config.clan.core.vars.generators.tailscale-traefik.files.cloudflare_token.path;
  dnsManagedComment = "Managed by kiln-factory-dns on ${fleet.coordinator} (onix-core modules/kiln-factory)";

  configDir = "${ownerHome}/.config/kiln/web-service";
  credentialsDir = "${configDir}/credentials";
  workDir = "${ownerHome}/git/.kiln-web-service";
  proxyWorkDir = "${workDir}/tailnet-proxy";
  proxyRuntimeDirName = "kiln-tailnet-proxy";
  proxyRuntimeDir = "/run/${proxyRuntimeDirName}";
  implementationDb = "/var/lib/${fleet.serviceUser}/implementation.sqlite";

  proxyTokenHexLength = 64;
  workerConnections = 64;
  consoleClientMaxBodySize = "8m";
  explorationClientMaxBodySize = "512k";
  proxyConnectTimeout = "5s";
  proxyIoTimeout = "30s";
  smokeCurlTimeoutSeconds = 10;

  # Single declarative workspace manifest (`kiln.factory-workspace.v1`)
  # replacing the 10-flag user drop-in (`work.conf`).
  workspaceConfig = json.generate "kiln-factory-workspace.json" {
    schema = "kiln.factory-workspace.v1";
    profile = "${configDir}/service.json";
    access = "${configDir}/access.json";
    sources = "${configDir}/sources.json";
    fleet = "${configDir}/fleet.json";
    ci = {
      automation = "${configDir}/automation.json";
    };
    review = {
      reviews = "${configDir}/reviews.json";
      code_review = "${configDir}/code-review.json";
      work = "${configDir}/work.json";
      cobs = "${configDir}/cobs.json";
    };
    observations = {
      implementation_work = implementationDb;
    };
  };

  prepareTailnetAuthorization = pkgs.writeShellApplication {
    name = "kiln-prepare-tailnet-authorization";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      set -euo pipefail
      credential="$CREDENTIALS_DIRECTORY/proxy.token"
      if [[ $(stat -c %s "$credential") != "${toString proxyTokenHexLength}" ]]; then
        echo "kiln-tailnet-proxy: proxy.token must be exactly ${toString proxyTokenHexLength} hex bytes" >&2
        exit 1
      fi
      token=$(<"$credential")
      if [[ ! "$token" =~ ^[0-9a-fA-F]{${toString proxyTokenHexLength}}$ ]]; then
        echo "kiln-tailnet-proxy: proxy.token must contain only hex digits" >&2
        exit 1
      fi
      umask 0077
      printf 'proxy_set_header X-Kiln-Proxy-Key "%s";\n' "$token" > "$RUNTIME_DIRECTORY/authorization.conf"
    '';
  };

  explorationTailnetConf = pkgs.writeText "kiln-website-exploration-tailnet.conf" ''
    # Synthetic local examples only; never replaces the authenticated web console.
    map $http_origin $kiln_example_origin_allowed {
        default 0;
        "" 1;
        "https://${hostName}:${toString explorationPort}" 1;
    }
    map $http_origin $kiln_example_upstream_origin {
        default $http_origin;
        "https://${hostName}:${toString explorationPort}" "http://${loopback}:${toString explorationUpstreamPort}";
    }

    server {
        listen ${tailnetIpv4}:${toString explorationPort} ssl;
        listen [${tailnetIpv6}]:${toString explorationPort} ssl;
        ssl_certificate "${credentialsDir}/tailnet-certificate.pem";
        ssl_certificate_key "${credentialsDir}/tailnet-key.pem";
        ssl_protocols TLSv1.3;
        server_name ${hostName};
        client_max_body_size ${explorationClientMaxBodySize};
        if ($http_host != "${hostName}:${toString explorationPort}") { return 403; }
        if ($kiln_example_origin_allowed = 0) { return 403; }

        location = /_kiln_example_verify {
            internal;
            proxy_pass http://${loopback}:${toString proxyAuthPort}/verify;
            proxy_pass_request_body off;
            proxy_set_header Content-Length "";
            proxy_set_header Host "kiln-proxy-auth";
            proxy_set_header Authorization "";
            proxy_set_header Cookie "";
            proxy_set_header Origin "";
            proxy_set_header X-Kiln-Principal "";
            proxy_set_header X-Kiln-Peer $kiln_peer_socket;
            include "${proxyRuntimeDir}/authorization.conf";
        }

        location / {
            auth_request /_kiln_example_verify;
            proxy_pass http://${loopback}:${toString explorationUpstreamPort};
            proxy_http_version 1.1;
            proxy_set_header Host "${loopback}:${toString explorationUpstreamPort}";
            proxy_set_header Origin $kiln_example_upstream_origin;
            proxy_set_header Authorization "";
            proxy_set_header Cookie "";
            proxy_set_header X-Kiln-Principal "";
            proxy_set_header X-Kiln-Peer "";
            proxy_set_header X-Kiln-Proxy-Key "";
            proxy_set_header Connection "";
            proxy_buffering off;
            proxy_request_buffering off;
            proxy_next_upstream off;
            proxy_redirect off;
            proxy_connect_timeout ${proxyConnectTimeout};
            proxy_read_timeout ${proxyIoTimeout};
            proxy_send_timeout ${proxyIoTimeout};
        }
    }
  '';

  mkConsoleUpstreamProxy =
    {
      upstreamOrigin,
      upstreamPath ? "",
    }:
    ''
      proxy_set_header Authorization "";
      proxy_set_header X-Kiln-Principal $kiln_principal;
      proxy_set_header X-Kiln-Peer "";
      proxy_pass https://${loopback}:${toString consolePort}${upstreamPath};
      proxy_http_version 1.1;
      proxy_set_header Host "localhost:${toString consolePort}";
      proxy_set_header Origin ${upstreamOrigin};
      proxy_set_header Connection "";
      include "${proxyRuntimeDir}/authorization.conf";
      proxy_ssl_server_name on;
      proxy_ssl_name localhost;
      proxy_ssl_trusted_certificate "${credentialsDir}/ca.pem";
      proxy_ssl_verify on;
      proxy_ssl_protocols TLSv1.3;
      proxy_buffering off;
      proxy_request_buffering off;
      proxy_next_upstream off;
      proxy_redirect off;
      proxy_connect_timeout ${proxyConnectTimeout};
      proxy_read_timeout ${proxyIoTimeout};
      proxy_send_timeout ${proxyIoTimeout};
    '';

  mkConsoleLocations =
    {
      suffix,
      verifyLocation,
      upstreamOrigin,
    }:
    ''
      location = /cockpit {
          auth_request ${verifyLocation};
          root ${pkgs.emptyDirectory};
          try_files /__kiln_cockpit_redirect @kiln_cockpit_redirect_${suffix};
      }

      location @kiln_cockpit_redirect_${suffix} {
          return 301 /cockpit/;
      }

      location = /cockpit/ssr {
          auth_request ${verifyLocation};
          auth_request_set $kiln_principal $upstream_http_x_kiln_principal;
          ${mkConsoleUpstreamProxy {
            inherit upstreamOrigin;
            upstreamPath = "/cockpit";
          }}
      }

      location = /cockpit/action {
          auth_request ${verifyLocation};
          auth_request_set $kiln_principal $upstream_http_x_kiln_principal;
          ${mkConsoleUpstreamProxy { inherit upstreamOrigin; }}
      }

      location ^~ /cockpit/ {
          auth_request ${verifyLocation};
          alias ${mantleBundlesDir}/kiln-cockpit-wasm/current/;
          index index.html;
          try_files $uri /cockpit/index.html;
          gzip_static on;
          gzip_vary on;
          gzip_proxied any;
          add_header Cache-Control "no-cache";
      }

      location = / {
          auth_request ${verifyLocation};
          auth_request_set $kiln_principal $upstream_http_x_kiln_principal;
          root ${pkgs.emptyDirectory};
          try_files /__kiln_root_dispatch @kiln_root_dispatch_${suffix};
      }

      location @kiln_root_dispatch_${suffix} {
          if ($arg_page = "") {
              return 302 /cockpit/;
          }
          ${mkConsoleUpstreamProxy { inherit upstreamOrigin; }}
      }

      location / {
          auth_request ${verifyLocation};
          auth_request_set $kiln_principal $upstream_http_x_kiln_principal;
          ${mkConsoleUpstreamProxy { inherit upstreamOrigin; }}
      }
    '';

  tailnetProxyConf = pkgs.writeText "kiln-tailscale-proxy.conf" ''
    worker_processes 1;
    daemon off;
    pid ${proxyWorkDir}/nginx.pid;
    error_log stderr warn;
    events { worker_connections ${toString workerConnections}; }
    http {
        map_hash_bucket_size 128;
        access_log off;
        absolute_redirect off;
        default_type application/octet-stream;
        types {
            application/wasm wasm;
            application/javascript js mjs;
            text/html html;
            text/css css;
            application/json json;
            image/svg+xml svg;
            image/png png;
        }
        client_max_body_size ${consoleClientMaxBodySize};
        client_body_temp_path ${proxyWorkDir}/client-body;
        proxy_temp_path ${proxyWorkDir}/proxy-temp;

        map $http_origin $kiln_origin_allowed {
            default 0;
            "" 1;
            "https://${hostName}:${toString consolePort}" 1;
        }
        map $http_origin $kiln_upstream_origin {
            default $http_origin;
            "https://${hostName}:${toString consolePort}" "https://localhost:${toString consolePort}";
        }
        map $http_origin $kiln_public_origin_allowed {
            default 0;
            "" 1;
            "https://${publicDomain}" 1;
        }
        map $http_origin $kiln_public_upstream_origin {
            default $http_origin;
            "https://${publicDomain}" "https://localhost:${toString consolePort}";
        }
        map $remote_addr $kiln_peer_socket {
            default "$remote_addr:$remote_port";
            ~: "[$remote_addr]:$remote_port";
        }
        map $proxy_protocol_addr $kiln_pp_peer_socket {
            default "$proxy_protocol_addr:$proxy_protocol_port";
            ~: "[$proxy_protocol_addr]:$proxy_protocol_port";
        }

        include ${explorationTailnetConf};

        server {
            listen ${loopback}:${toString traefikUpstreamPort} proxy_protocol;
            server_name ${publicDomain};
            set_real_ip_from ${loopback};
            real_ip_header proxy_protocol;
            allow 100.64.0.0/10;
            allow fd7a:115c:a1e0::/48;
            deny all;
            if ($http_host != "${publicDomain}") { return 403; }
            if ($kiln_public_origin_allowed = 0) { return 403; }

            location = /_kiln_verify_pp {
                internal;
                proxy_pass http://${loopback}:${toString proxyAuthPort}/verify;
                proxy_pass_request_body off;
                proxy_set_header Content-Length "";
                proxy_set_header Host "kiln-proxy-auth";
                proxy_set_header Authorization "";
                proxy_set_header Origin "";
                proxy_set_header X-Kiln-Principal "";
                proxy_set_header X-Kiln-Peer $kiln_pp_peer_socket;
                include "${proxyRuntimeDir}/authorization.conf";
            }

            ${mkConsoleLocations {
              suffix = "pp";
              verifyLocation = "/_kiln_verify_pp";
              upstreamOrigin = "$kiln_public_upstream_origin";
            }}
        }

        server {
            listen ${tailnetIpv4}:${toString consolePort} ssl;
            listen [${tailnetIpv6}]:${toString consolePort} ssl;
            ssl_certificate "${credentialsDir}/tailnet-certificate.pem";
            ssl_certificate_key "${credentialsDir}/tailnet-key.pem";
            ssl_protocols TLSv1.3;
            server_name ${hostName};
            if ($http_host != "${hostName}:${toString consolePort}") { return 403; }
            if ($kiln_origin_allowed = 0) { return 403; }

            location = /_kiln_verify {
                internal;
                proxy_pass http://${loopback}:${toString proxyAuthPort}/verify;
                proxy_pass_request_body off;
                proxy_set_header Content-Length "";
                proxy_set_header Host "kiln-proxy-auth";
                proxy_set_header Authorization "";
                proxy_set_header Origin "";
                proxy_set_header X-Kiln-Principal "";
                proxy_set_header X-Kiln-Peer $kiln_peer_socket;
                include "${proxyRuntimeDir}/authorization.conf";
            }

            ${mkConsoleLocations {
              suffix = "ts";
              verifyLocation = "/_kiln_verify";
              upstreamOrigin = "$kiln_upstream_origin";
            }}
        }
    }
  '';

  publishDns = pkgs.writeShellApplication {
    name = "kiln-factory-dns";
    runtimeInputs = [
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      set -euo pipefail
      token="$(cat "$CREDENTIALS_DIRECTORY/cloudflare_token")"
      cf() {
        local method="$1" path="$2" body="''${3:-}"
        local args=(
          --silent --show-error --request "$method"
          --header "Authorization: Bearer $token"
          --header "Content-Type: application/json"
        )
        if [ -n "$body" ]; then
          args+=(--data "$body")
        fi
        local response
        response="$(curl "''${args[@]}" "https://api.cloudflare.com/client/v4/$path")"
        if [ "$(jq -r '.success' <<< "$response")" != "true" ]; then
          echo "kiln-factory-dns: $method $path failed: $(jq -c '.errors' <<< "$response")" >&2
          return 1
        fi
        printf '%s\n' "$response"
      }

      zone="$(cf GET "zones?name=${dnsZone}" | jq -r '.result[0].id // empty')"
      if [ -z "$zone" ]; then
        echo "kiln-factory-dns: Cloudflare zone ${dnsZone} not found" >&2
        exit 1
      fi

      records="$(cf GET "zones/$zone/dns_records?type=A&name=${publicDomain}")"
      first_id="$(jq -r '.result[0].id // empty' <<< "$records")"
      first_content="$(jq -r '.result[0].content // empty' <<< "$records")"
      first_proxied="$(jq -r '.result[0].proxied // false' <<< "$records")"
      payload="$(jq -nc \
        --arg name ${lib.escapeShellArg publicDomain} \
        --arg content ${lib.escapeShellArg tailnetIpv4} \
        --arg comment ${lib.escapeShellArg dnsManagedComment} \
        '{type: "A", name: $name, content: $content, ttl: 1, proxied: false, comment: $comment}')"

      if [ -z "$first_id" ]; then
        cf POST "zones/$zone/dns_records" "$payload" > /dev/null
        echo "created A ${publicDomain} -> ${tailnetIpv4}"
      elif [ "$first_content" != ${lib.escapeShellArg tailnetIpv4} ] || [ "$first_proxied" != "false" ]; then
        cf PUT "zones/$zone/dns_records/$first_id" "$payload" > /dev/null
        echo "updated A ${publicDomain} -> ${tailnetIpv4}"
      fi

      while read -r extra; do
        [ -n "$extra" ] || continue
        cf DELETE "zones/$zone/dns_records/$extra" > /dev/null
        echo "deleted duplicate A ${publicDomain} ($extra)"
      done < <(jq -r '.result[1:][].id' <<< "$records")
    '';
  };

  kilnCliShim = pkgs.writeShellScriptBin "kiln" ''
    exec ${kilnCli}/bin/kiln "$@"
  '';

  smokeCheck = pkgs.writeShellApplication {
    name = "kiln-factory-smoke";
    runtimeInputs = [
      pkgs.bubblewrap
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.systemd
      pkgs.util-linux
      mantlePkg
    ];
    text = ''
      set -euo pipefail
      units=(
        kiln-fleet.service
        kiln-web-service.service
        kiln-web-proxy-auth.service
        kiln-website-exploration.service
        kiln-tailnet-proxy.service
      )
      for unit in "''${units[@]}"; do
        state="$(systemctl is-active "$unit" || true)"
        if [ "$state" != "active" ]; then
          echo "FAIL unit $unit is $state" >&2
          exit 1
        fi
        echo "OK   unit $unit active"
      done

      ${kilnCli}/bin/kiln doctor --config ${lib.escapeShellArg "${workspaceConfig}"}

      if [ "$(id -u)" -eq 0 ]; then
        runuser -u ${lib.escapeShellArg ownerUser} -- \
          ${kilnCli}/bin/kiln mantle doctor \
            --mantle ${lib.escapeShellArg "${mantlePkg}/bin/mantle"} \
            --bwrap ${lib.escapeShellArg "${pkgs.bubblewrap}/bin/bwrap"} \
            --store ${lib.escapeShellArg mantleStoreDir} \
            --state-dir ${lib.escapeShellArg mantleStateDir}
      else
        ${kilnCli}/bin/kiln mantle doctor \
          --mantle ${lib.escapeShellArg "${mantlePkg}/bin/mantle"} \
          --bwrap ${lib.escapeShellArg "${pkgs.bubblewrap}/bin/bwrap"} \
          --store ${lib.escapeShellArg mantleStoreDir} \
          --state-dir ${lib.escapeShellArg mantleStateDir}
      fi
      echo "OK   mantle host doctor (${mantleStoreDir})"

      mantle_smoke_root="$(mktemp -d /tmp/kiln-factory-mantle-smoke.XXXXXX)"
      trap 'rm -rf "$mantle_smoke_root"' EXIT
      mkdir -p "$mantle_smoke_root/store" "$mantle_smoke_root/state"
      if [ "$(id -u)" -eq 0 ]; then
        chown -R ${lib.escapeShellArg "${ownerUser}:${ownerGroup}"} "$mantle_smoke_root"
        build1="$(runuser -u ${lib.escapeShellArg ownerUser} -- \
          ${kilnCli}/bin/kiln mantle build \
            --plan ${lib.escapeShellArg mantleCanaryPlan} \
            --mantle ${lib.escapeShellArg "${mantlePkg}/bin/mantle"} \
            --bwrap ${lib.escapeShellArg "${pkgs.bubblewrap}/bin/bwrap"} \
            --store "$mantle_smoke_root/store" \
            --state-dir "$mantle_smoke_root/state" \
            --json)"
        build2="$(runuser -u ${lib.escapeShellArg ownerUser} -- \
          ${kilnCli}/bin/kiln mantle build \
            --plan ${lib.escapeShellArg mantleCanaryPlan} \
            --mantle ${lib.escapeShellArg "${mantlePkg}/bin/mantle"} \
            --bwrap ${lib.escapeShellArg "${pkgs.bubblewrap}/bin/bwrap"} \
            --store "$mantle_smoke_root/store" \
            --state-dir "$mantle_smoke_root/state" \
            --json)"
      else
        build1="$(${kilnCli}/bin/kiln mantle build \
          --plan ${lib.escapeShellArg mantleCanaryPlan} \
          --mantle ${lib.escapeShellArg "${mantlePkg}/bin/mantle"} \
          --bwrap ${lib.escapeShellArg "${pkgs.bubblewrap}/bin/bwrap"} \
          --store "$mantle_smoke_root/store" \
          --state-dir "$mantle_smoke_root/state" \
          --json)"
        build2="$(${kilnCli}/bin/kiln mantle build \
          --plan ${lib.escapeShellArg mantleCanaryPlan} \
          --mantle ${lib.escapeShellArg "${mantlePkg}/bin/mantle"} \
          --bwrap ${lib.escapeShellArg "${pkgs.bubblewrap}/bin/bwrap"} \
          --store "$mantle_smoke_root/store" \
          --state-dir "$mantle_smoke_root/state" \
          --json)"
      fi
      if [ "$(jq -r '.outcome + ":" + .cache' <<< "$build1")" != "success:miss" ]; then
        echo "FAIL mantle canary build 1 unexpected: $build1" >&2
        exit 1
      fi
      if [ "$(jq -r '.outcome + ":" + .cache' <<< "$build2")" != "success:local_hit" ]; then
        echo "FAIL mantle canary build 2 unexpected: $build2" >&2
        exit 1
      fi
      echo "OK   mantle canary build (miss -> local_hit, nar_sha256=$(jq -r '.products[0].nar_sha256' <<< "$build2"))"

      check_http() {
        local label="$1"
        local url="$2"
        local use_local_ca="''${3:-no}"
        local code
        local tls_args=()
        if [ "$use_local_ca" = "yes" ] && [ -r ${lib.escapeShellArg "${credentialsDir}/ca.pem"} ]; then
          tls_args=(--cacert ${lib.escapeShellArg "${credentialsDir}/ca.pem"})
        fi
        code="$(curl "''${tls_args[@]}" --location --silent --show-error --output /dev/null --write-out '%{http_code}' --max-time ${toString smokeCurlTimeoutSeconds} "$url")"
        if [ "$code" != "200" ]; then
          echo "FAIL $label ($url) -> HTTP $code" >&2
          exit 1
        fi
        echo "OK   $label ($url) -> HTTP $code"
      }

      check_http "fleet-claims" "${fleet.serverUrl}/v1/claims"
      check_http "factory-console-domain" "https://${publicDomain}/"
      check_http "factory-cockpit-ssr" "https://${publicDomain}/cockpit/ssr"
      check_http "factory-console-legacy" "https://${publicDomain}/?page=runs"
      check_http "factory-console-ts" "https://${hostName}:${toString consolePort}/" yes
      check_http "website-exploration" "https://${hostName}:${toString explorationPort}/examples" yes

      mantle_status="$(curl --location --silent --show-error --fail --max-time ${toString smokeCurlTimeoutSeconds} "https://${publicDomain}/api/mantle/status")"
      if [ "$(jq -r '[.schema, (.available | tostring), (.doctor_ok | tostring)] | join(":")' <<< "$mantle_status")" != "kiln.mantle-status.v1:true:true" ]; then
        echo "FAIL factory-mantle-status unexpected: $mantle_status" >&2
        exit 1
      fi
      echo "OK   factory-mantle-status (https://${publicDomain}/api/mantle/status -> schema=kiln.mantle-status.v1 available=true doctor_ok=true)"
      echo "ALL KILN FACTORY CHECKS PASSED"
    '';
  };
in
{
  system.build.kilnFactoryWorkspaceConfig = workspaceConfig;
  system.build.kilnFactoryTailnetProxyConf = tailnetProxyConf;
  system.build.kilnFactorySmoke = smokeCheck;

  environment.systemPackages = [
    kilnCliShim
    kilnBranchFsFuse
    smokeCheck
  ];

  systemd.tmpfiles.rules = [
    "d ${mantleBundlesDir}/kiln-web-service 0755 ${ownerUser} ${ownerGroup} -"
    "d ${mantleBundlesDir}/kiln-fleet 0755 ${ownerUser} ${ownerGroup} -"
    "d ${mantleBundlesDir}/kiln-cockpit-wasm 0755 ${ownerUser} ${ownerGroup} -"
  ];

  # Seed atomic Mantle active-bundle symlinks from the pinned Nix store paths.
  # Preserves any newer hot-shipped bundle across reboots/unrelated activations
  # whenever `.nix-pin` still matches, while advancing atomically whenever an
  # intentional `onix-deploy` updates the pinned Nix store path.
  system.activationScripts.kilnMantleBundleSeed = lib.stringAfter [ "users" ] ''
    ${pkgs.coreutils}/bin/install -d -m 0755 -o ${lib.escapeShellArg ownerUser} -g ${lib.escapeShellArg ownerGroup} \
      ${lib.escapeShellArg mantleRoot} \
      ${lib.escapeShellArg mantleStoreDir} \
      ${lib.escapeShellArg mantleBundlesDir}
    ${pkgs.coreutils}/bin/chmod 0755 \
      ${lib.escapeShellArg mantleRoot} \
      ${lib.escapeShellArg mantleStoreDir} \
      ${lib.escapeShellArg mantleBundlesDir}

    seed_bundle() {
      local name="$1"
      local target="$2"
      local dir="${mantleBundlesDir}/$name"
      local cur="$dir/current"
      local pin="$dir/.nix-pin"

      ${pkgs.coreutils}/bin/install -d -m 0755 -o ${lib.escapeShellArg ownerUser} -g ${lib.escapeShellArg ownerGroup} "$dir"
      ${pkgs.coreutils}/bin/chmod 0755 "$dir"

      local prev_pin=""
      if [ -f "$pin" ]; then
        prev_pin="$(${pkgs.coreutils}/bin/cat "$pin" 2>/dev/null || true)"
      fi

      if [ ! -e "$cur" ] || [ "$prev_pin" != "$target" ]; then
        local tmp_link="$dir/.current.tmp.$$"
        local tmp_pin="$dir/.nix-pin.tmp.$$"
        ${pkgs.coreutils}/bin/ln -sfn "$target" "$tmp_link"
        ${pkgs.coreutils}/bin/chown -h ${lib.escapeShellArg "${ownerUser}:${ownerGroup}"} "$tmp_link"
        ${pkgs.coreutils}/bin/mv -Tf "$tmp_link" "$cur"
        printf '%s\n' "$target" > "$tmp_pin"
        ${pkgs.coreutils}/bin/chown ${lib.escapeShellArg "${ownerUser}:${ownerGroup}"} "$tmp_pin"
        ${pkgs.coreutils}/bin/chmod 0644 "$tmp_pin"
        ${pkgs.coreutils}/bin/mv -f "$tmp_pin" "$pin"
      else
        ${pkgs.coreutils}/bin/chown -h ${lib.escapeShellArg "${ownerUser}:${ownerGroup}"} "$cur" 2>/dev/null || true
      fi
    }

    seed_bundle "kiln-web-service" ${lib.escapeShellArg "${kilnWebService}"}
    seed_bundle "kiln-fleet" ${lib.escapeShellArg "${kilnFleet}"}
    seed_bundle "kiln-cockpit-wasm" ${lib.escapeShellArg "${cockpitWebPkg}"}
  '';

  # Narrow passwordless restart rules so `kiln ship --execute --restart-unit`
  # can atomically restart hot-shipped services without root or password prompts.
  security.sudo.extraRules = [
    {
      users = [ ownerUser ];
      runAs = "root";
      commands = [
        {
          command = "${pkgs.systemd}/bin/systemctl restart kiln-web-service.service";
          options = [ "NOPASSWD" ];
        }
        {
          command = "${pkgs.systemd}/bin/systemctl restart kiln-fleet.service";
          options = [ "NOPASSWD" ];
        }
        {
          command = "/run/current-system/sw/bin/systemctl restart kiln-web-service.service";
          options = [ "NOPASSWD" ];
        }
        {
          command = "/run/current-system/sw/bin/systemctl restart kiln-fleet.service";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  services.traefik.dynamicConfigOptions = {
    tls.options.kiln-http11 = {
      minVersion = "VersionTLS13";
      alpnProtocols = [ "http/1.1" ];
    };
    tcp = {
      routers.kiln-factory = {
        entryPoints = [ "websecure" ];
        rule = "HostSNI(`${publicDomain}`)";
        service = "kiln-factory";
        tls = {
          certResolver = "letsencrypt";
          options = "kiln-http11";
        };
      };
      services.kiln-factory.loadBalancer = {
        proxyProtocol.version = 2;
        servers = [
          { address = "${loopback}:${toString traefikUpstreamPort}"; }
        ];
      };
    };
  };

  systemd.services.kiln-factory-dns = {
    description = "Publish DNS-only tailnet A record for ${publicDomain}";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    startAt = "hourly";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe publishDns;
      LoadCredential = [ "cloudflare_token:${cloudflareTokenFile}" ];
      Restart = "on-failure";
      RestartSec = "1min";
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      NoNewPrivileges = true;
    };
  };

  systemd.services.kiln-web-service = {
    description = "Kiln Factory OS web console and CI control plane";
    after = [
      "network-online.target"
      "kiln-fleet.service"
    ];
    wants = [
      "network-online.target"
      "kiln-fleet.service"
    ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [
      workspaceConfig
      kilnWebService
    ];
    path = [
      pkgs.bubblewrap
      pkgs.coreutils
      pkgs.git
      pkgs.jujutsu
      pkgs.openssh
      pkgs.openssl
      mantlePkg
    ];
    environment = {
      HOME = ownerHome;
      KILN_MANTLE_STORE = mantleStoreDir;
      KILN_MANTLE_STATE = mantleStateDir;
      KILN_MANTLE_BUILDERS_FILE = mantleBuildersFile;
      KILN_MANTLE_PROJECTS_FILE = mantleProjectsFile;
      KILN_MANTLE_RUST_CACHE_SOCKET = mantleRustCacheSocket;
      KILN_MANTLE_CANARY_PLAN = mantleCanaryPlan;
    };
    unitConfig = {
      ConditionPathExists = "${configDir}/service.json";
      StartLimitIntervalSec = 60;
      StartLimitBurst = 3;
    };
    serviceConfig = {
      Type = "notify";
      NotifyAccess = "main";
      User = ownerUser;
      Group = ownerGroup;
      SupplementaryGroups = [ fleet.serviceUser ];
      WorkingDirectory = workDir;
      ExecStartPre = "${mantleBundlesDir}/kiln-web-service/current/bin/kiln-web-service check --config ${workspaceConfig}";
      ExecStart = "${mantleBundlesDir}/kiln-web-service/current/bin/kiln-web-service serve --config ${workspaceConfig}";
      Restart = "on-failure";
      RestartSec = 5;
      TimeoutStartSec = 60;
      TimeoutStopSec = 30;
      KillSignal = "SIGTERM";
      KillMode = "control-group";
      UMask = "0077";
      NoNewPrivileges = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      LimitNOFILE = 1024;
      TasksMax = 128;
      MemoryMax = "1G";
      CPUQuota = "200%";
    };
  };

  systemd.services.kiln-web-proxy-auth = {
    description = "Kiln registered Tailscale peer identity resolver";
    requires = [ "kiln-web-service.service" ];
    after = [ "kiln-web-service.service" ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ kilnWebService ];
    unitConfig = {
      ConditionPathExists = "${configDir}/access.json";
      StartLimitIntervalSec = 60;
      StartLimitBurst = 3;
    };
    serviceConfig = {
      Type = "notify";
      NotifyAccess = "main";
      User = ownerUser;
      Group = ownerGroup;
      WorkingDirectory = workDir;
      ExecStart = "${mantleBundlesDir}/kiln-web-service/current/bin/kiln-web-service proxy-auth --access ${configDir}/access.json";
      Restart = "on-failure";
      RestartSec = 5;
      TimeoutStartSec = 15;
      TimeoutStopSec = 15;
      KillSignal = "SIGTERM";
      KillMode = "control-group";
      UMask = "0077";
      NoNewPrivileges = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      LimitNOFILE = 256;
      TasksMax = 32;
      MemoryMax = "256M";
      CPUQuota = "100%";
    };
  };

  systemd.services.kiln-website-exploration = {
    description = "Kiln disposable website exploration";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      User = ownerUser;
      Group = ownerGroup;
      ExecStart = "${kilnExploration}/bin/kiln-website-exploration --port ${toString explorationUpstreamPort}";
      Restart = "on-failure";
      RestartSec = "2s";
      TimeoutStopSec = "30s";
      UMask = "0077";
      NoNewPrivileges = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
    };
  };

  systemd.services.kiln-tailnet-proxy = {
    description = "Origin-checked tailnet proxy for Kiln Factory console and exploration";
    requires = [
      "kiln-web-service.service"
      "kiln-web-proxy-auth.service"
      "kiln-website-exploration.service"
      "tailscaled.service"
    ];
    after = [
      "kiln-web-service.service"
      "kiln-web-proxy-auth.service"
      "kiln-website-exploration.service"
      "tailscaled.service"
      "network-online.target"
    ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [
      tailnetProxyConf
      explorationTailnetConf
    ];
    unitConfig = {
      ConditionPathExists = "${credentialsDir}/proxy.token";
    };
    serviceConfig = {
      Type = "exec";
      User = ownerUser;
      Group = ownerGroup;
      WorkingDirectory = proxyWorkDir;
      RuntimeDirectory = proxyRuntimeDirName;
      RuntimeDirectoryMode = "0700";
      LoadCredential = "proxy.token:${credentialsDir}/proxy.token";
      ExecStartPre = [
        "${lib.getExe prepareTailnetAuthorization}"
        "${pkgs.nginx}/bin/nginx -t -e stderr -p ${proxyWorkDir}/ -c ${tailnetProxyConf}"
      ];
      ExecStart = "${pkgs.nginx}/bin/nginx -e stderr -p ${proxyWorkDir}/ -c ${tailnetProxyConf}";
      Restart = "on-failure";
      RestartSec = 5;
      TimeoutStartSec = 15;
      TimeoutStopSec = 15;
      KillSignal = "SIGQUIT";
      KillMode = "control-group";
      UMask = "0077";
      NoNewPrivileges = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      LimitNOFILE = 256;
      TasksMax = 16;
      MemoryMax = "256M";
      CPUQuota = "100%";
    };
  };
}
