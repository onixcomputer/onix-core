# Declarative `onix-mesh` Aspen Dataspace continuity service (`onix-mesh-continuity.service`).
#
# Replaces legacy SSH tunnel polling (`rex-fleet-tunnels`) and the single-host
# `britton-desktop:7444` Tailscale Serve SPOF with peer-to-peer Aspen Dataspace
# continuity (`onix.mesh.continuity.dataspace.v1`) across all 5 fleet hosts
# (`britton-desktop`, `aspen1`, `aspen2`, `aspen3`, `britton-mac-pro`).
#
# Imported by both `modules/rex/nixos.nix` and `modules/rex/shared.nix` so NixOS
# deduplicates the module cleanly with a single authoritative owner of
# `services.onix-mesh` and `onix-mesh-continuity.service`.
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
  cfg = config.services.onix-mesh;
  json = pkgs.formats.json { };
  hostName = config.networking.hostName;
  isFleetHost = builtins.elem hostName fleet.agentHosts;
  hasLanInterface = builtins.hasAttr hostName fleet.lanInterfaces;
  lanInterface = fleet.lanInterfaces.${hostName} or null;
  lanAddress = fleet.lanAddresses.${hostName} or "127.0.0.1";
  irohEndpointId = fleet.irohEndpointIds.${hostName} or null;

  localContinuityUrl = "http://127.0.0.1:${toString cfg.continuityHttpPort}";

  defaultPeers = lib.mapAttrsToList (peerHost: addr: {
    host = peerHost;
    lan_address = addr;
    iroh_port = cfg.irohPort;
    continuity_http_port = cfg.continuityHttpPort;
    continuity_url = "http://${addr}:${toString cfg.continuityHttpPort}";
    dataspace_port = cfg.dataspacePort;
    iroh_endpoint_id = fleet.irohEndpointIds.${peerHost};
    iroh_url = "iroh://${fleet.irohEndpointIds.${peerHost}}@${addr}:${toString cfg.irohPort}";
  }) (lib.filterAttrs (peerHost: _: peerHost != hostName) fleet.lanAddresses);

  peerContinuityUrls = map (peer: peer.continuity_url) cfg.peers;

  meshConfigFile = json.generate "onix-mesh-config.json" {
    schema = "onix.mesh.continuity.v1";
    node_id = "node:${hostName}";
    host = hostName;
    mode = cfg.continuityMode;
    dataspace_port = cfg.dataspacePort;
    transport = "iroh-direct-lan";
    local_continuity_url = localContinuityUrl;
    continuity_http_port = cfg.continuityHttpPort;
    iroh_listen_address = "${lanAddress}:${toString cfg.irohPort}";
    iroh_port = cfg.irohPort;
    iroh_endpoint_id = irohEndpointId;
    iroh_fleet_registry = "/etc/kiln/iroh-fleet.json";
    legacy_ssh_tunnels = cfg.legacySshTunnels.enable;
    peers = cfg.peers;
  };
in
{
  options.services.onix-mesh = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = isFleetHost;
      description = ''
        Enable `onix-mesh` Aspen Dataspace continuity (`onix-mesh-continuity.service`)
        and declarative peer mesh discovery (`/etc/aspen-fabric/onix-mesh.json`).
        Defaults to `true` on all 5 fleet hosts (`britton-desktop`, `aspen1`,
        `aspen2`, `aspen3`, `britton-mac-pro`).
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../pkgs/rex-niri { headless = true; };
      defaultText = lib.literalExpression "pkgs.callPackage ../../pkgs/rex-niri { headless = true; }";
      description = "Headless pure-Rust `rex-niri` package serving the `onix-mesh` continuity daemon.";
    };

    user = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "onix-mesh";
      description = "Dedicated unprivileged system user running `onix-mesh-continuity.service`.";
    };

    group = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "onix-mesh";
      description = "Primary group owning `onix-mesh` continuity state.";
    };

    stateDir = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "/var/lib/onix-mesh";
      description = "Durable local state directory for `onix-mesh` continuity metadata and snapshots.";
    };

    continuityMode = lib.mkOption {
      type = lib.types.enum [
        "dataspace"
        "legacy-ssh"
      ];
      default = "dataspace";
      description = ''
        Active continuity transport mode. Defaults to `"dataspace"` (Aspen
        Dataspace peer mesh via `onix.mesh.continuity.dataspace.v1`), retiring
        SSH tunnel polling and hardcoded `britton-desktop:7444` SPOF.
      '';
    };

    dataspacePort = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "onix.mesh.continuity.dataspace.v1";
      description = "Aspen Dataspace protocol port ID used for peer continuity replication.";
    };

    continuityHttpPort = lib.mkOption {
      type = lib.types.port;
      default = 18090;
      description = ''
        Loopback HTTP/SSE continuity endpoint port served by `onix-mesh-continuity.service`
        (default 18090, conflict-free with Traefik :18080 and desktop `rex-niri-daemon` :18080/:18088).
      '';
    };

    irohPort = lib.mkOption {
      type = lib.types.port;
      default = 9436;
      description = "Direct RFC1918 LAN UDP port for `onix-mesh` Iroh QUIC continuity peer sync.";
    };

    peers = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      default = defaultPeers;
      description = "Peer fleet hosts participating in `onix-mesh` Aspen Dataspace continuity.";
    };

    legacySshTunnels = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Backward-compatible opt-in toggle allowing legacy `rex-niri tunnels`
          SSH polling on hosts that explicitly require an SSH bridge. Defaults
          to `false` under `onix-mesh` Aspen Dataspace continuity.
        '';
      };
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open `irohPort` UDP strictly on the host's direct LAN interface when present in the fleet inventory.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          lib.hasPrefix "/" cfg.stateDir
          && !(lib.hasInfix ".." cfg.stateDir)
          && !(lib.hasPrefix "/nix/store" cfg.stateDir)
          && !(lib.hasPrefix "/run/secrets" cfg.stateDir);
        message = "services.onix-mesh.stateDir must be a durable local absolute path outside /nix/store and /run/secrets (got ${cfg.stateDir})";
      }
      {
        assertion = !(config.services.traefik.enable or false) || cfg.continuityHttpPort != 18080;
        message = "services.onix-mesh.continuityHttpPort=18080 conflicts with services.traefik (127.0.0.1:18080); keep default 18090 or choose a non-18080 port";
      }
    ];

    users.groups.${cfg.group} = { };
    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.group;
      home = cfg.stateDir;
      description = "Onix Mesh Aspen Dataspace continuity daemon";
    };

    environment.etc."aspen-fabric/onix-mesh.json".source = meshConfigFile;

    environment.variables = {
      ONIX_MESH_CONFIG = "/etc/aspen-fabric/onix-mesh.json";
      ONIX_MESH_CONTINUITY_MODE = cfg.continuityMode;
      ONIX_MESH_DATASPACE_PORT = cfg.dataspacePort;
      ONIX_MESH_CONTINUITY_URL = localContinuityUrl;
      ONIX_MESH_PEERS = lib.concatStringsSep "," peerContinuityUrls;
      REX_NIRI_PORT_MESH_BASE_URL = lib.mkDefault localContinuityUrl;
      REX_NIRI_LEGACY_SSH_TUNNELS = if cfg.legacySshTunnels.enable then "1" else "0";
    };

    networking.firewall.interfaces = lib.mkIf (cfg.openFirewall && hasLanInterface) {
      ${lanInterface}.allowedUDPPorts = [ cfg.irohPort ];
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.stateDir} 0750 ${cfg.user} ${cfg.group} -"
      "d /run/onix-mesh 0750 ${cfg.user} ${cfg.group} -"
    ];

    systemd.services.onix-mesh-continuity = {
      description = "Onix Mesh Aspen Dataspace continuity daemon (${cfg.dataspacePort}, :${toString cfg.continuityHttpPort})";
      wantedBy = [ "multi-user.target" ];
      after = [
        "local-fs.target"
        "network-online.target"
      ];
      wants = [ "network-online.target" ];
      restartTriggers = [ meshConfigFile ];
      environment = {
        HOME = cfg.stateDir;
        XDG_STATE_HOME = cfg.stateDir;
        XDG_RUNTIME_DIR = "/run/onix-mesh";
        ONIX_MESH_CONFIG = "/etc/aspen-fabric/onix-mesh.json";
        ONIX_MESH_CONTINUITY_MODE = cfg.continuityMode;
        ONIX_MESH_DATASPACE_PORT = cfg.dataspacePort;
        ONIX_MESH_CONTINUITY_URL = localContinuityUrl;
        ONIX_MESH_PEERS = lib.concatStringsSep "," peerContinuityUrls;
        REX_NIRI_PORT_MESH_PORT = toString cfg.continuityHttpPort;
        REX_NIRI_IROH_GROUP = "bots.liquid";
        REX_NIRI_LEGACY_SSH_TUNNELS = if cfg.legacySshTunnels.enable then "1" else "0";
      };
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = cfg.group;
        StateDirectory = "onix-mesh";
        StateDirectoryMode = "0750";
        RuntimeDirectory = "onix-mesh";
        RuntimeDirectoryMode = "0750";
        WorkingDirectory = cfg.stateDir;
        ExecStart = "${lib.getExe' cfg.package "rex-niri"} daemon";
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 20;
        KillSignal = "SIGTERM";
        UMask = "0027";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        InaccessiblePaths = [ "/run/secrets" ];
        ReadWritePaths = [
          cfg.stateDir
          "/run/onix-mesh"
        ];
        RestrictSUIDSGID = true;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictNamespaces = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
        ];
        SystemCallArchitectures = "native";
      };
    };
  };
}
