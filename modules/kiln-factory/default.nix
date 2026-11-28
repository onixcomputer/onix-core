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
  kilnWebService = kilnPackages.web-service;
  kilnExploration = kilnPackages.website-exploration;

  ownerUser = fleet.user;
  ownerGroup = config.users.users.${ownerUser}.group;
  ownerHome = config.users.users.${ownerUser}.home;

  hostName = "${fleet.coordinator}.bison-tailor.ts.net";
  tailnetIpv4 = fleet.coordinatorAddress;
  tailnetIpv6 = "fd7a:115c:a1e0::c401:2b0c";
  loopback = "127.0.0.1";

  consolePort = 9443;
  explorationPort = 9444;
  proxyAuthPort = 8099;
  explorationUpstreamPort = 18787;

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

  tailnetProxyConf = pkgs.writeText "kiln-tailscale-proxy.conf" ''
    worker_processes 1;
    daemon off;
    pid ${proxyWorkDir}/nginx.pid;
    error_log stderr warn;
    events { worker_connections ${toString workerConnections}; }
    http {
        map_hash_bucket_size 128;
        access_log off;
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
        map $remote_addr $kiln_peer_socket {
            default "$remote_addr:$remote_port";
            ~: "[$remote_addr]:$remote_port";
        }

        include ${explorationTailnetConf};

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

            location / {
                auth_request /_kiln_verify;
                auth_request_set $kiln_principal $upstream_http_x_kiln_principal;
                proxy_set_header Authorization "";
                proxy_set_header X-Kiln-Principal $kiln_principal;
                proxy_set_header X-Kiln-Peer "";
                proxy_pass https://${loopback}:${toString consolePort};
                proxy_http_version 1.1;
                proxy_set_header Host "localhost:${toString consolePort}";
                proxy_set_header Origin $kiln_upstream_origin;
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
            }
        }
    }
  '';

  kilnCliShim = pkgs.writeShellScriptBin "kiln" ''
    exec ${kilnCli}/bin/kiln "$@"
  '';

  smokeCheck = pkgs.writeShellApplication {
    name = "kiln-factory-smoke";
    runtimeInputs = [
      pkgs.curl
      pkgs.systemd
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

      check_http() {
        local label="$1"
        local url="$2"
        local code
        local tls_args=()
        if [[ "$url" == https://* ]] && [ -r ${lib.escapeShellArg "${credentialsDir}/ca.pem"} ]; then
          tls_args=(--cacert ${lib.escapeShellArg "${credentialsDir}/ca.pem"})
        fi
        code="$(curl "''${tls_args[@]}" --silent --show-error --output /dev/null --write-out '%{http_code}' --max-time ${toString smokeCurlTimeoutSeconds} "$url")"
        if [ "$code" != "200" ]; then
          echo "FAIL $label ($url) -> HTTP $code" >&2
          exit 1
        fi
        echo "OK   $label ($url) -> HTTP $code"
      }

      check_http "fleet-claims" "${fleet.serverUrl}/v1/claims"
      check_http "factory-console" "https://${hostName}:${toString consolePort}/"
      check_http "website-exploration" "https://${hostName}:${toString explorationPort}/examples"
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
    smokeCheck
  ];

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
    restartTriggers = [ workspaceConfig ];
    path = [
      pkgs.coreutils
      pkgs.git
      pkgs.jujutsu
      pkgs.openssh
      pkgs.openssl
    ];
    environment = {
      HOME = ownerHome;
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
      ExecStartPre = "${kilnWebService}/bin/kiln-web-service check --config ${workspaceConfig}";
      ExecStart = "${kilnWebService}/bin/kiln-web-service serve --config ${workspaceConfig}";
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
      ExecStart = "${kilnWebService}/bin/kiln-web-service proxy-auth --access ${configDir}/access.json";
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
