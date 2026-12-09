{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
  rexNiri = pkgs.callPackage ../../pkgs/rex-niri { };
  tailscaleEnabled = config.services.tailscale.enable or false;
  hasBrittonr = config.users.users ? brittonr;
  tailscaleServeEnabled = tailscaleEnabled && hasBrittonr;
  tailscaleServePort = 7443;
  portMeshServeEnabled = config.onix.rex.portMeshServe.enable;
  portMeshServePort = 7444;
  portMeshLocalPort = config.onix.rex.portMeshServe.localPort;
  portMeshBaseUrl = "https://britton-desktop.bison-tailor.ts.net:${toString portMeshServePort}";
  isBrittonDesktop = config.networking.hostName == "britton-desktop";

  rexOpenMesh = pkgs.writeShellApplication {
    name = "rex-open-mesh";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.xdg-utils
      rex
    ];
    text = ''
      if [ "$#" -lt 1 ]; then
        echo "Usage: rex-open-mesh <url-or-path> [...]" >&2
        exit 1
      fi

      in_rex=0
      if [ -n "''${REX_SESSION:-}" ] || [ -n "''${REX_BLOCK:-}" ]; then
        in_rex=1
      fi

      base_url="''${REX_NIRI_PORT_MESH_BASE_URL:-${portMeshBaseUrl}}"
      base_url="''${base_url%/}"

      short_host="''${REX_OPEN_MESH_HOST:-$(uname -n | tr '[:upper:]' '[:lower:]')}"
      short_host="''${short_host%%.*}"
      short_host="''${short_host:-local}"

      rewrite_url() {
        local url="$1"
        local port rest suffix
        shopt -s nocasematch
        if [[ "$url" =~ ^https?://(localhost|127\.0\.0\.1|\[::1\]):([0-9]+)([/?#].*)?$ ]]; then
          shopt -u nocasematch
          port="''${BASH_REMATCH[2]}"
          rest="''${BASH_REMATCH[3]:-}"
          if [[ "$port" != 0* ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ]; then
            if [ -z "$rest" ]; then
              suffix="/"
            elif [[ "$rest" == /* ]]; then
              suffix="$rest"
            else
              suffix="/''${rest}"
            fi
            printf '%s/p/%s/%s%s\n' "$base_url" "$short_host" "$port" "$suffix"
            return 0
          fi
        else
          shopt -u nocasematch
        fi
        printf '%s\n' "$url"
      }

      if [ "$in_rex" -eq 1 ]; then
        rewritten_args=()
        for arg in "$@"; do
          rewritten_args+=("$(rewrite_url "$arg")")
        done
        exec rex open "''${rewritten_args[@]}"
      fi

      exec xdg-open "$@"
    '';
  };

  fleetEndpoints = {
    britton-desktop = "https://britton-desktop.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen3 = "https://aspen3-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen1 = "https://aspen1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen2 = "https://aspen2-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    britton-air = "https://brittonrs-macbook-air.bison-tailor.ts.net:${toString tailscaleServePort}";
    instantfill-vm = "https://instantfill-vm.bison-tailor.ts.net";
  };
  peerFleetEndpoints = lib.filterAttrs (host: _: host != config.networking.hostName) fleetEndpoints;

  rexTailscaleServe = pkgs.writeShellApplication {
    name = "rex-tailscale-serve";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      config.services.tailscale.package
    ];
    text = ''
      uid="$(id -u brittonr)"
      for _ in $(seq 1 30); do
        if tailscale status --peers=false --json 2>/dev/null | jq -e '.BackendState == "Running"' >/dev/null 2>&1; then
          tailscale serve --bg --https=${toString tailscaleServePort} "unix:/run/user/''${uid}/rex/tailnet.sock"
          ${lib.optionalString portMeshServeEnabled ''
            tailscale serve --bg --https=${toString portMeshServePort} "http://127.0.0.1:${toString portMeshLocalPort}"
          ''}
          exit 0
        fi
        sleep 1
      done
      echo "rex-tailscale-serve: tailscale is not running after 30s" >&2
      exit 1
    '';
  };

  rexHostsSeed = pkgs.writeShellApplication {
    name = "rex-hosts-seed";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      rex
    ];
    text = ''
      hosts_json=""
      for _ in $(seq 1 10); do
        if hosts_json="$(rex --autostart=false --timeout 3s hosts list --json 2>/dev/null)"; then
          break
        fi
        sleep 1
      done

      if [ -z "$hosts_json" ]; then
        echo "rex-hosts-seed: rex hosts list did not succeed within 10s" >&2
        exit 1
      fi

      seed_host() {
        local label="$1"
        local endpoint="$2"

        if printf '%s\n' "$hosts_json" | jq -e --arg label "$label" '
          any(((.hosts // [])[] | (.host // .)); (.label // "" | ascii_downcase) == ($label | ascii_downcase))
        ' >/dev/null; then
          if ! printf '%s\n' "$hosts_json" | jq -e --arg label "$label" --arg ep "$endpoint" '
            any(((.hosts // [])[] | (.host // .));
              ((.label // "" | ascii_downcase) == ($label | ascii_downcase))
              and (((.endpoints // []) | index($ep)) != null)
            )
          ' >/dev/null; then
            local -a args=(--endpoint "$endpoint")
            local existing
            while IFS= read -r existing; do
              if [ -n "$existing" ] && [ "$existing" != "$endpoint" ]; then
                args+=(--endpoint "$existing")
              fi
            done < <(printf '%s\n' "$hosts_json" | jq -r --arg label "$label" '
              ((.hosts // [])[] | (.host // .))
              | select((.label // "" | ascii_downcase) == ($label | ascii_downcase))
              | (.endpoints // [])[]
            ')
            rex --autostart=false --timeout 5s hosts edit "$label" "''${args[@]}"
          fi
        else
          rex --autostart=false --timeout 5s hosts add "$label" "$endpoint"
        fi
      }

      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (
          label: endpoint: "seed_host ${lib.escapeShellArg label} ${lib.escapeShellArg endpoint}"
        ) peerFleetEndpoints
      )}
    '';
  };

  rexAutoResurrect = pkgs.writeShellApplication {
    name = "rex-auto-resurrect";
    runtimeInputs = [
      pkgs.coreutils
      rex
    ];
    text = ''
      export PATH="/etc/profiles/per-user/''${USER:-brittonr}/bin:''${HOME}/.nix-profile/bin:$PATH"
      if ! command -v rex-niri >/dev/null 2>&1; then
        exit 0
      fi

      ls_out=""
      ready=0
      for _ in $(seq 1 10); do
        if ls_out="$(rex --autostart=false --timeout 2s ls 2>/dev/null)"; then
          ready=1
          break
        fi
        sleep 1
      done

      if [ "$ready" -ne 1 ]; then
        echo "rex-auto-resurrect: rex server did not become ready within 10s" >&2
        exit 0
      fi

      live_count=0
      line_no=0
      while IFS= read -r line; do
        line_no=$((line_no + 1))
        if [ "$line_no" -le 1 ]; then
          continue
        fi
        if [ -n "''${line//[[:space:]]/}" ]; then
          live_count=$((live_count + 1))
        fi
      done <<< "$ls_out"

      if [ "$live_count" -ne 0 ]; then
        exit 0
      fi

      state_home="''${XDG_STATE_HOME:-''${HOME}/.local/state}"
      snapshot_file="''${state_home}/rex-niri/snapshots/local.json"
      if [ -s "$snapshot_file" ]; then
        exec rex-niri resurrect local
      fi
    '';
  };
in
{
  options.onix.rex.portMeshServe = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = config.networking.hostName == "aspen3" || isBrittonDesktop;
      description = ''
        Expose the local rex-niri Port Mesh HTTP dashboard/proxy
        (127.0.0.1:<localPort>) over Tailscale Serve on tailnet-only HTTPS port
        7444. Keep disabled on hosts without a running rex-niri Port Mesh
        listener, or set `localPort` away from 18080 when Traefik owns
        127.0.0.1:18080.
      '';
    };

    localPort = lib.mkOption {
      type = lib.types.port;
      default = if isBrittonDesktop then 18088 else 18080;
      description = ''
        Local loopback port on which rex-niri's Port Mesh HTTP server listens.
        Override away from 18080 on hosts where Traefik owns 127.0.0.1:18080.
      '';
    };
  };

  config = {
    assertions = [
      {
        assertion =
          !portMeshServeEnabled || !(config.services.traefik.enable or false) || (portMeshLocalPort != 18080);
        message = "onix.rex.portMeshServe.enable with localPort = 18080 conflicts with services.traefik (127.0.0.1:18080).";
      }
    ];

    # r[impl onix.rex.personal-server]
    environment.systemPackages = [
      rex
      rexNiri
      rexOpenMesh
    ];
    users.users.brittonr.linger = true;

    systemd = {
      user.services = {
        rex = {
          description = "Rex personal terminal server";
          path = [
            "/etc/profiles/per-user/brittonr"
            "/run/current-system/sw"
            rexNiri
            rexOpenMesh
            pkgs.curl
          ];
          wantedBy = [ "default.target" ];
          # Rex hosts live terminal, agent, and deploy sessions; never stop or
          # restart it during switch-to-configuration or an in-flight deploy
          # running inside Rex will kill itself mid-switch before the start phase.
          restartIfChanged = false;
          stopIfChanged = false;
          unitConfig.ConditionUser = "brittonr";
          environment = {
            # Keep SSH to machines without xterm-rex working without changing ssh_config.
            REX_TERM = "xterm-256color";
            GODEBUG = "";
            REX_CGROUP_DELEGATED = "1";
            REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
            BROWSER = "rex-open-mesh";
          };
          serviceConfig = {
            Type = "notify";
            ExecStart = "${lib.getExe rex} server run --config ${./init.lua}${lib.optionalString tailscaleEnabled " --extra-listen tailnet-serve://%t/rex/tailnet.sock"}";
            Restart = "on-failure";
            RestartSec = "5s";
            KillMode = "mixed";
            OOMPolicy = "continue";
            Delegate = true;
            DelegateSubgroup = "server";
          };
        };

        rex-port-mesh = lib.mkIf (portMeshServeEnabled && isBrittonDesktop) {
          description = "Always-on headless Rex Port Mesh daemon (britton-desktop :${toString portMeshServePort})";
          path = [
            "/etc/profiles/per-user/brittonr"
            "/run/current-system/sw"
            rex
            rexNiri
            pkgs.curl
          ];
          after = [
            "network-online.target"
            "rex.service"
          ];
          wants = [ "rex.service" ];
          wantedBy = [ "default.target" ];
          # Rex hosts live terminal, agent, and deploy sessions; never stop or
          # restart it during switch-to-configuration or an in-flight deploy
          # running inside Rex will kill itself mid-switch before the start phase.
          restartIfChanged = false;
          stopIfChanged = false;
          unitConfig.ConditionUser = "brittonr";
          environment = {
            REX_NIRI_PORT_MESH_PORT = toString portMeshLocalPort;
            REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
            REX_NIRI_KILN_URL = "http://100.110.43.11:8095";
            REX_NIRI_SPEACHES_URL = "http://aspen3-1.bison-tailor.ts.net:13305";
            REX_NIRI_SPEACHES_MODEL = "Whisper-Large-v3-Turbo";
            REX_NIRI_ALLOW_REMOTE_OPEN = "aspen3,aspen1,aspen2,britton-air,cproof-brittonr";
            REX_NIRI_IROH_GROUP = "bots.liquid";
          };
          serviceConfig = {
            Type = "simple";
            ExecStart = "${lib.getExe' rexNiri "rex-niri"} daemon";
            Restart = "on-failure";
            RestartSec = "3s";
          };
        };

        rex-hosts-seed = lib.mkIf tailscaleServeEnabled {
          description = "Seed personal NixOS Rex fleet hosts into rex hosts";
          after = [
            "rex.service"
            "network-online.target"
          ];
          wants = [ "rex.service" ];
          wantedBy = [ "default.target" ];
          # Rex hosts live terminal, agent, and deploy sessions; never stop or
          # restart it during switch-to-configuration or an in-flight deploy
          # running inside Rex will kill itself mid-switch before the start phase.
          restartIfChanged = false;
          stopIfChanged = false;
          unitConfig.ConditionUser = "brittonr";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe rexHostsSeed;
          };
        };

        rex-auto-resurrect = {
          description = "Safely resurrect local rex-niri snapshot when rex starts with zero sessions";
          path = [
            "/etc/profiles/per-user/brittonr"
            "/run/current-system/sw"
          ];
          after = [ "rex.service" ];
          wants = [ "rex.service" ];
          wantedBy = [ "default.target" ];
          # Rex hosts live terminal, agent, and deploy sessions; never stop or
          # restart it during switch-to-configuration or an in-flight deploy
          # running inside Rex will kill itself mid-switch before the start phase.
          restartIfChanged = false;
          stopIfChanged = false;
          unitConfig.ConditionUser = "brittonr";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe rexAutoResurrect;
          };
        };
      };

      services.rex-tailscale-serve = lib.mkIf tailscaleServeEnabled {
        description = "Expose personal Rex server via host Tailscale Serve (:${toString tailscaleServePort}${lib.optionalString portMeshServeEnabled ", Port Mesh :${toString portMeshServePort}"})";
        after = [
          "tailscaled.service"
          "network-online.target"
          # Run after host-specific Serve owners so :7443 layers onto their config.
          "collie-serve.service"
          "searxng-serve.service"
        ];
        wants = [
          "tailscaled.service"
          "network-online.target"
        ];
        partOf = [ "collie-serve.service" ];
        wantedBy = [
          "multi-user.target"
          "collie-serve.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe rexTailscaleServe;
          Restart = "on-failure";
          RestartSec = "10s";
        };
      };
    };
  };
}
