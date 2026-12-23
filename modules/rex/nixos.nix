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
  nuBin = lib.getExe pkgs.nushell;
  tailscaleBin = lib.getExe config.services.tailscale.package;
  rexBin = lib.getExe rex;
  tailscaleEnabled = config.services.tailscale.enable or false;
  legacyTailscaleServeEnabled = config.onix.rex.legacyTailscaleServe.enable;
  hasBrittonr = config.users.users ? brittonr;
  tailscaleServeEnabled = legacyTailscaleServeEnabled && tailscaleEnabled && hasBrittonr;
  tailscaleServePort = 7443;
  isBrittonDesktop = config.networking.hostName == "britton-desktop";
  isAspen3 = config.networking.hostName == "aspen3";
  meshCfg = config.services.onix-mesh;
  portMeshServeEnabled = config.onix.rex.portMeshServe.enable;
  portMeshServePort = 7444;
  portMeshLocalPort = config.onix.rex.portMeshServe.localPort;
  kilnUrl = if isBrittonDesktop then "http://127.0.0.1:8095" else "http://192.168.1.252:8095";
  speachesUrl = if isAspen3 then "http://127.0.0.1:13305" else "http://192.168.1.132:13305";
  legacyPortMeshBaseUrl =
    if isBrittonDesktop then
      "https://britton-desktop.bison-tailor.ts.net:${toString portMeshServePort}"
    else
      "https://${config.networking.hostName}.bison-tailor.ts.net:${toString portMeshServePort}";

  # Direct-LAN SSH endpoints for hosts opting out of Tailscale Serve
  # (upstream `rex` 1.0.1 does not support `iroh://` server endpoints).
  aspenNativeFleetEndpoints = {
    britton-desktop = "ssh://brittonr@192.168.1.252";
    aspen1 = "ssh://brittonr@192.168.1.239";
    aspen2 = "ssh://brittonr@192.168.1.130";
    aspen3 = "ssh://brittonr@192.168.1.132";
    britton-mac-pro = "ssh://brittonr@192.168.1.52";
  };
  legacyTailscaleFleetEndpoints = {
    britton-desktop = "https://britton-desktop.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen3 = "https://aspen3-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen1 = "https://aspen1.bison-tailor.ts.net:${toString tailscaleServePort}";
    aspen2 = "https://aspen2-1.bison-tailor.ts.net:${toString tailscaleServePort}";
    britton-mac-pro = "https://britton-mac-pro.bison-tailor.ts.net:${toString tailscaleServePort}";
    britton-air = "https://brittonrs-macbook-air.bison-tailor.ts.net:${toString tailscaleServePort}";
    instantfill-vm = "https://instantfill-vm.bison-tailor.ts.net";
  };
  fleetEndpoints =
    if legacyTailscaleServeEnabled then
      legacyTailscaleFleetEndpoints
    else
      aspenNativeFleetEndpoints;
  peerFleetEndpoints = lib.filterAttrs (host: _: host != config.networking.hostName) fleetEndpoints;
  peerEndpointsJson = builtins.toJSON peerFleetEndpoints;

  rexTailscaleServe = pkgs.writeTextFile {
    name = "rex-tailscale-serve";
    destination = "/bin/rex-tailscale-serve";
    executable = true;
    text = ''
      #!${nuBin}
      let uid = (^${lib.getExe' pkgs.coreutils "id"} -u brittonr | str trim)
      for _ in 1..30 {
        let st = (do { ^${tailscaleBin} status --peers=false --json } | complete)
        if $st.exit_code == 0 {
          let parsed = (try { $st.stdout | from json --strict } catch { {} })
          if (($parsed.BackendState? | default "") == "Running") {
            ^${tailscaleBin} serve --bg --https=${toString tailscaleServePort} $"unix:/run/user/($uid)/rex/tailnet.sock"
            ${lib.optionalString portMeshServeEnabled ''
              ^${tailscaleBin} serve --bg --https=${toString portMeshServePort} "http://127.0.0.1:${toString portMeshLocalPort}"
            ''}
            exit 0
          }
        }
        sleep 1sec
      }
      print -e "rex-tailscale-serve: tailscale is not running after 30s"
      exit 1
    '';
  };

  rexHostsSeed = pkgs.writeTextFile {
    name = "rex-hosts-seed";
    destination = "/bin/rex-hosts-seed";
    executable = true;
    text = ''
      #!${nuBin}
      mut hosts_json = ""
      for _ in 1..10 {
        let res = (do { ^${rexBin} --autostart=false --timeout 3s hosts list --json } | complete)
        if $res.exit_code == 0 and ($res.stdout | str trim | is-not-empty) {
          $hosts_json = $res.stdout
          break
        }
        sleep 1sec
      }

      if ($hosts_json | is-empty) {
        print -e "rex-hosts-seed: rex hosts list did not succeed within 10s"
        exit 1
      }

      let parsed = (try { $hosts_json | from json --strict } catch { { hosts: [] } })
      let current_hosts = (
        ($parsed.hosts? | default [])
        | each {|entry| if ($entry.host? != null) { $entry.host } else { $entry } }
      )
      let desired = (${builtins.toJSON peerEndpointsJson} | from json --strict)

      for row in ($desired | transpose label endpoint) {
        let target_label = ($row.label | str lowercase)
        let matching = ($current_hosts | where {|h| (($h.label? | default "" | str lowercase) == $target_label) })
        if ($matching | is-not-empty) {
          let existing_eps = ($matching | each {|h| ($h.endpoints? | default []) } | flatten)
          if not ($row.endpoint in $existing_eps) {
            mut args = [--endpoint $row.endpoint]
            for ep in $existing_eps {
              if ($ep | is-not-empty) and ($ep != $row.endpoint) {
                $args = ($args | append [--endpoint $ep])
              }
            }
            ^${rexBin} --autostart=false --timeout 5s hosts edit $row.label ...$args
          }
        } else {
          ^${rexBin} --autostart=false --timeout 5s hosts add $row.label $row.endpoint
        }
      }
    '';
  };

  rexAutoResurrect = pkgs.writeTextFile {
    name = "rex-auto-resurrect";
    destination = "/bin/rex-auto-resurrect";
    executable = true;
    text = ''
      #!${nuBin}
      let rex_niri_bin = "${lib.getExe' rexNiri "rex-niri"}"
      mut ls_out = ""
      mut ready = false
      for _ in 1..10 {
        let res = (do { ^${rexBin} --autostart=false --timeout 2s ls } | complete)
        if $res.exit_code == 0 {
          $ls_out = $res.stdout
          $ready = true
          break
        }
        sleep 1sec
      }

      if not $ready {
        print -e "rex-auto-resurrect: rex server did not become ready within 10s"
        exit 0
      }

      let live_rows = (
        $ls_out
        | lines
        | skip 1
        | where {|line| ($line | str trim | is-not-empty) }
      )
      if ($live_rows | length) > 0 {
        exit 0
      }

      let state_home = ($env.XDG_STATE_HOME? | default $"($env.HOME)/.local/state")
      let snapshot_file = $"($state_home)/rex-niri/snapshots/local.json"
      if ($snapshot_file | path exists) and ((ls $snapshot_file | get 0.size) > 0b) {
        ^$rex_niri_bin resurrect local --resume-programs
      }
    '';
  };

  peerIrohUrls = map (peer: peer.iroh_url) meshCfg.peers;
in
{
  imports = [
    ./onix-mesh.nix
  ];

  options.onix.rex = {
    portMeshServe = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Opt-in legacy Tailscale Serve HTTP bridge exposing the local rex-niri
          Port Mesh dashboard/proxy (`127.0.0.1:<localPort>`) on tailnet HTTPS
          port 7444. Defaults to `false`: `services.onix-mesh` Aspen Dataspace
          continuity (`onix.mesh.continuity.dataspace.v1`) is the active default
          across all fleet hosts, retiring the `britton-desktop:7444` SPOF.
        '';
      };

      localPort = lib.mkOption {
        type = lib.types.port;
        default = if isBrittonDesktop then 18088 else 18080;
        description = ''
          Local loopback port on which rex-niri's Port Mesh HTTP server listens
          when `portMeshServe.enable = true` (or desktop `rex-niri-daemon`).
          Override away from 18080 on hosts where Traefik owns 127.0.0.1:18080.
        '';
      };
    };

    legacyTailscaleServe = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Opt-in legacy Tailscale Serve listener (`--extra-listen tailnet-serve://...`,
          `rex-tailscale-serve.service`, and `*.bison-tailor.ts.net:7443` host seeds).
          Defaults to `false`: Rex and `onix-mesh` run Aspen-native over direct-LAN
          Iroh QUIC (:9436) with zero default Tailscale dependency.
        '';
      };
    };

    legacySshTunnels = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Opt-in compatibility flag re-enabling legacy SSH tunnel polling in
          `rex-niri tunnels`. Defaults to `false` under `onix-mesh` Aspen
          Dataspace continuity.
        '';
      };
    };
  };

  config = {
    services.onix-mesh.legacySshTunnels.enable = lib.mkDefault config.onix.rex.legacySshTunnels.enable;

    assertions = [
      {
        assertion =
          !portMeshServeEnabled
          || !(config.services.traefik.enable or false)
          || portMeshLocalPort != 18080;
        message = "onix.rex.portMeshServe.enable with localPort=18080 conflicts with services.traefik (127.0.0.1:18080); set onix.rex.portMeshServe.localPort to a non-18080 port (e.g. 18088).";
      }
    ];

    # r[impl onix.rex.personal-server]
    environment.systemPackages = [ rex ];
    users.users.brittonr.linger = true;

    systemd = {
      user.services = {
        rex = {
          description = "Rex personal terminal server";
          path = [
            "/etc/profiles/per-user/brittonr"
            "/run/current-system/sw"
          ];
          wantedBy = [ "default.target" ];
          # Rex hosts live terminal, agent, and deploy sessions; never stop or
          # restart it during switch-to-configuration or an in-flight deploy
          # running inside Rex will kill itself mid-switch before the start phase.
          restartIfChanged = false;
          stopIfChanged = false;
          unitConfig.ConditionUser = "brittonr";
          environment =
            {
              # Keep SSH to machines without xterm-rex working without changing ssh_config.
              REX_TERM = "xterm-256color";
              GODEBUG = "";
              REX_CGROUP_DELEGATED = "1";
              ONIX_MESH_CONFIG = "/etc/aspen-fabric/onix-mesh.json";
              ONIX_MESH_CONTINUITY_MODE = meshCfg.continuityMode;
              ONIX_MESH_DATASPACE_PORT = meshCfg.dataspacePort;
              ONIX_MESH_CONTINUITY_URL = "http://127.0.0.1:${toString meshCfg.continuityHttpPort}";
              ONIX_MESH_PEERS = lib.concatStringsSep "," peerIrohUrls;
              REX_NIRI_LEGACY_SSH_TUNNELS = if meshCfg.legacySshTunnels.enable then "1" else "0";
            }
            // lib.optionalAttrs portMeshServeEnabled {
              REX_NIRI_PORT_MESH_BASE_URL = legacyPortMeshBaseUrl;
            };
          serviceConfig = {
            Type = "notify";
            ExecStart = "${lib.getExe rex} server run --config ${./init.lua}${lib.optionalString (legacyTailscaleServeEnabled && tailscaleEnabled) " --extra-listen tailnet-serve://%t/rex/tailnet.sock"}";
            Restart = "on-failure";
            RestartSec = "5s";
            KillMode = "mixed";
            OOMPolicy = "continue";
            Delegate = true;
            DelegateSubgroup = "server";
          };
        };

        # Opt-in legacy Tailscale Serve :7444 Port Mesh bridge (retired by default
        # in favor of `services.onix-mesh` / `onix-mesh-continuity.service`).
        rex-port-mesh = lib.mkIf (portMeshServeEnabled && isBrittonDesktop) {
          description = "Opt-in legacy headless Rex Port Mesh bridge (:${toString portMeshServePort})";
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
          unitConfig.ConditionUser = "brittonr";
          environment = {
            REX_NIRI_PORT_MESH_PORT = toString portMeshLocalPort;
            REX_NIRI_PORT_MESH_BASE_URL = legacyPortMeshBaseUrl;
            ONIX_MESH_CONFIG = "/etc/aspen-fabric/onix-mesh.json";
            ONIX_MESH_CONTINUITY_MODE = meshCfg.continuityMode;
            ONIX_MESH_PEERS = lib.concatStringsSep "," peerIrohUrls;
            REX_NIRI_KILN_URL = kilnUrl;
            REX_NIRI_SPEACHES_URL = speachesUrl;
            REX_NIRI_SPEACHES_MODEL = "Whisper-Large-v3-Turbo";
            REX_NIRI_ALLOW_REMOTE_OPEN = "aspen3,aspen1,aspen2,britton-mac-pro,britton-air,cproof-brittonr";
            REX_NIRI_IROH_GROUP = "bots.liquid";
            REX_NIRI_LEGACY_SSH_TUNNELS = if meshCfg.legacySshTunnels.enable then "1" else "0";
          };
          serviceConfig = {
            Type = "simple";
            ExecStart = "${lib.getExe' rexNiri "rex-niri"} daemon";
            Restart = "on-failure";
            RestartSec = "3s";
          };
        };

        rex-hosts-seed = lib.mkIf hasBrittonr {
          description = "Seed personal NixOS Rex fleet hosts into rex hosts";
          after = [
            "rex.service"
            "network-online.target"
          ];
          wants = [ "rex.service" ];
          wantedBy = [ "default.target" ];
          unitConfig.ConditionUser = "brittonr";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${rexHostsSeed}/bin/rex-hosts-seed";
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
          unitConfig.ConditionUser = "brittonr";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${rexAutoResurrect}/bin/rex-auto-resurrect";
          };
        };
      };

      services.rex-tailscale-serve = lib.mkIf tailscaleServeEnabled {
        description = "Expose personal Rex server via host Tailscale Serve (:${toString tailscaleServePort}${lib.optionalString portMeshServeEnabled ", legacy Port Mesh :${toString portMeshServePort}"})";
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
          ExecStart = "${rexTailscaleServe}/bin/rex-tailscale-serve";
          Restart = "on-failure";
          RestartSec = "10s";
        };
      };
    };
  };
}
