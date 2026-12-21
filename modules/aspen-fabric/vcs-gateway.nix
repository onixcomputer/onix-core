# Declarative Aspen VCS Gateway NixOS module (`aspen-vcs-gateway.service`).
#
# Provides local CAS/Redb object storage and CoW workspace synchronization
# (`/var/lib/aspen-vcs`) over direct-LAN Aspen/Iroh QUIC across all 5 fleet
# hosts (`britton-desktop`, `aspen1`, `aspen2`, `aspen3`, `britton-mac-pro`).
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
  cfg = config.services.aspen-vcs-gateway;
  json = pkgs.formats.json { };
  hostName = config.networking.hostName;
  hasLanInterface = builtins.hasAttr hostName fleet.lanInterfaces;
  lanInterface = fleet.lanInterfaces.${hostName} or null;
  lanAddress = fleet.lanAddresses.${hostName} or "127.0.0.1";
  irohEndpointId = fleet.irohEndpointIds.${hostName} or null;

  fleetPeers = lib.mapAttrsToList (peerHost: addr: {
    host = peerHost;
    lan_address = addr;
    iroh_port = cfg.irohPort;
    iroh_endpoint_id = fleet.irohEndpointIds.${peerHost};
    iroh_url = "iroh://${fleet.irohEndpointIds.${peerHost}}@${addr}:${toString cfg.irohPort}";
  }) (lib.filterAttrs (peerHost: _: peerHost != hostName) fleet.lanAddresses);

  vcsGatewayConfigFile = json.generate "aspen-vcs-gateway-config.json" {
    schema = "aspen.vcs-gateway.config.v1";
    node_id = "node:${hostName}";
    host = hostName;
    listen_address = cfg.listenAddr;
    storage = {
      state_dir = cfg.stateDir;
      cas_dir = cfg.casDir;
      redb_index_path = cfg.redbPath;
      workspaces_dir = cfg.workspacesDir;
      cow_mode = cfg.cowMode;
      hash_algorithm = "blake3";
    };
    iroh = {
      transport = "iroh-direct-lan";
      dataspace_port = cfg.dataspacePort;
      listen_address = "${lanAddress}:${toString cfg.irohPort}";
      iroh_endpoint_id = irohEndpointId;
      iroh_fleet_registry = "/etc/kiln/iroh-fleet.json";
      allow_public_relays = false;
      peers = fleetPeers;
    };
  };
in
{
  options.services.aspen-vcs-gateway = {
    enable = lib.mkEnableOption ''
      Aspen VCS CAS/Redb + CoW workspace sync gateway over Aspen/Iroh
      (`aspen-vcs-gateway.service`)
    '';

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.molten.packages.${pkgs.stdenv.hostPlatform.system}.molten-startup-source-binding;
      defaultText = lib.literalExpression "inputs.molten.packages.\${pkgs.stdenv.hostPlatform.system}.molten-startup-source-binding";
      description = ''
        Package providing `bin/aspen-vcs` (or the pinned Molten distribution
        during staged rollout). `ConditionFileIsExecutable` guards activation
        cleanly until the standalone binary is installed.
      '';
    };

    binaryName = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "aspen-vcs";
      description = "Executable basename inside `package/bin/` invoked by `aspen-vcs-gateway.service`.";
    };

    user = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "aspen-vcs";
      description = "Dedicated unprivileged system user running `aspen-vcs-gateway.service`.";
    };

    group = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "aspen-vcs";
      description = "Primary group owning `/var/lib/aspen-vcs` CAS/Redb state.";
    };

    stateDir = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "/var/lib/aspen-vcs";
      description = "Durable local state root for Aspen VCS CAS blobs, Redb index, and CoW workspaces.";
    };

    casDir = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "${cfg.stateDir}/cas";
      defaultText = lib.literalExpression ''"\${config.services.aspen-vcs-gateway.stateDir}/cas"'';
      description = "Content-addressed BLAKE3 object store directory.";
    };

    redbPath = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "${cfg.stateDir}/index.redb";
      defaultText = lib.literalExpression ''"\${config.services.aspen-vcs-gateway.stateDir}/index.redb"'';
      description = "Embedded Redb metadata and tree-index database file path.";
    };

    workspacesDir = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "${cfg.stateDir}/workspaces";
      defaultText = lib.literalExpression ''"\${config.services.aspen-vcs-gateway.stateDir}/workspaces"'';
      description = "Copy-on-Write materialized workspace sync root.";
    };

    cowMode = lib.mkOption {
      type = lib.types.enum [
        "auto"
        "reflink"
        "overlayfs"
        "copy"
      ];
      default = "auto";
      description = "Copy-on-Write workspace materialization strategy (`auto` prefers reflink/ZFS/Btrfs cloning with fallback).";
    };

    listenAddr = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "127.0.0.1:9434";
      description = "Loopback-only HTTP/RPC gateway listen address for local VCS clients.";
    };

    irohPort = lib.mkOption {
      type = lib.types.port;
      default = 9435;
      description = "Direct RFC1918 LAN UDP port for Aspen VCS Iroh QUIC CAS/workspace sync.";
    };

    dataspacePort = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "onix.mesh.vcs.sync.v1";
      description = "Aspen Dataspace protocol port ID used for peer VCS object and CoW workspace sync.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open `irohPort` UDP strictly on the host's direct LAN interface when present in the fleet inventory.";
    };

    memoryMax = lib.mkOption {
      type = lib.types.nonEmptyStr;
      default = "1G";
      description = "Bounded systemd cgroup MemoryMax limit for `aspen-vcs-gateway.service`.";
    };

    tasksMax = lib.mkOption {
      type = lib.types.ints.positive;
      default = 256;
      description = "Bounded systemd cgroup TasksMax limit for `aspen-vcs-gateway.service`.";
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
        message = "services.aspen-vcs-gateway.stateDir must be a durable local absolute path outside /nix/store and /run/secrets (got ${cfg.stateDir})";
      }
      {
        assertion = lib.hasPrefix "127.0.0.1:" cfg.listenAddr || lib.hasPrefix "[::1]:" cfg.listenAddr;
        message = "services.aspen-vcs-gateway.listenAddr must bind loopback only (127.0.0.1:<port> or [::1]:<port>; got ${cfg.listenAddr})";
      }
      {
        assertion = !(lib.hasInfix ".." cfg.casDir) && !(lib.hasInfix ".." cfg.redbPath) && !(lib.hasInfix ".." cfg.workspacesDir);
        message = "services.aspen-vcs-gateway storage paths must not contain '..' traversal segments";
      }
    ];

    users.groups.${cfg.group} = { };
    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.group;
      home = cfg.stateDir;
      description = "Aspen VCS CAS/Redb + CoW workspace sync gateway";
    };

    environment.etc."aspen-fabric/vcs-gateway.json".source = vcsGatewayConfigFile;

    networking.firewall.interfaces = lib.mkIf (cfg.openFirewall && hasLanInterface) {
      ${lanInterface}.allowedUDPPorts = [ cfg.irohPort ];
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.stateDir} 0750 ${cfg.user} ${cfg.group} -"
      "d ${cfg.casDir} 0750 ${cfg.user} ${cfg.group} -"
      "d ${cfg.workspacesDir} 0750 ${cfg.user} ${cfg.group} -"
      "d /run/aspen-vcs 0750 ${cfg.user} ${cfg.group} -"
    ];

    systemd.services.aspen-vcs-gateway = {
      description = "Aspen VCS CAS/Redb + CoW workspace sync gateway over Aspen/Iroh";
      wantedBy = [ "multi-user.target" ];
      after = [
        "local-fs.target"
        "network-online.target"
      ];
      wants = [ "network-online.target" ];
      restartTriggers = [ vcsGatewayConfigFile ];
      unitConfig = {
        ConditionFileIsExecutable = "${cfg.package}/bin/${cfg.binaryName}";
      };
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = cfg.group;
        StateDirectory = "aspen-vcs";
        StateDirectoryMode = "0750";
        RuntimeDirectory = "aspen-vcs";
        RuntimeDirectoryMode = "0750";
        WorkingDirectory = cfg.stateDir;
        ExecStart = lib.concatStringsSep " " [
          "${cfg.package}/bin/${cfg.binaryName}"
          "gateway"
          "--config /etc/aspen-fabric/vcs-gateway.json"
          "--state-dir ${lib.escapeShellArg cfg.stateDir}"
          "--listen ${lib.escapeShellArg cfg.listenAddr}"
        ];
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 30;
        KillSignal = "SIGTERM";
        UMask = "0027";
        MemoryMax = cfg.memoryMax;
        TasksMax = cfg.tasksMax;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        MemoryDenyWriteExecute = true;
        InaccessiblePaths = [ "/run/secrets" ];
        ReadWritePaths = [
          cfg.stateDir
          "/run/aspen-vcs"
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
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
          "~@resources"
        ];
      };
    };
  };
}
