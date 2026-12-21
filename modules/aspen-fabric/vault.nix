# Declarative Aspen Vault NixOS module (`aspen-vault.service`).
#
# Serves envelope-encrypted fleet secrets over a local AF_UNIX SO_PEERCRED
# socket (`/run/aspen-vault/vault.sock`, mode 0660) backed by the 3-node
# always-on Molten Raft voter cluster (`britton-desktop`, `aspen1`, `aspen2`)
# and a 2-of-4 FROST threshold custodian manifest for quorum unsealing and
# root KEK rotation.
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
  cfg = config.onix.aspenFabric.vault;
  json = pkgs.formats.json { };
  hostName = config.networking.hostName;

  defaultClusterPeers = lib.mapAttrsToList (name: node: {
    node_id = name;
    lan_address = node.lanAddress;
    raft_port = cfg.raftPort;
    iroh_endpoint_id = fleet.irohEndpointIds.${name};
    voter = true;
  }) fleet.clusterNodes;

  defaultFrostCustodians = [
    {
      custodian_id = "custodian-britton-desktop";
      host = "britton-desktop";
      kind = "host-tpm2";
      iroh_endpoint_id = fleet.irohEndpointIds.britton-desktop;
      share_index = 1;
    }
    {
      custodian_id = "custodian-aspen1";
      host = "aspen1";
      kind = "host-tpm2";
      iroh_endpoint_id = fleet.irohEndpointIds.aspen1;
      share_index = 2;
    }
    {
      custodian_id = "custodian-aspen2";
      host = "aspen2";
      kind = "host-tpm2";
      iroh_endpoint_id = fleet.irohEndpointIds.aspen2;
      share_index = 3;
    }
    {
      custodian_id = "custodian-operator-yubikey";
      host = "britton-mac-pro";
      kind = "hardware-token";
      iroh_endpoint_id = fleet.irohEndpointIds.britton-mac-pro;
      share_index = 4;
    }
  ];

  frostManifestFile = json.generate "aspen-vault-frost-custodians.json" {
    schema = "aspen.vault.frost-custodians.v1";
    ciphersuite = "FROST-ED25519-SHA512-v1";
    threshold = cfg.frost.threshold;
    total_shares = builtins.length cfg.frost.custodians;
    custodians = cfg.frost.custodians;
  };

  vaultConfigFile = json.generate "aspen-vault-config.json" {
    schema = "aspen.vault.config.v1";
    node_id = hostName;
    socket = {
      path = cfg.socketPath;
      mode = cfg.socketMode;
      auth = "so_peercred";
      allowed_groups = [ cfg.socketGroup ];
    };
    state_dir = cfg.stateDir;
    raft = {
      listen_address = "${fleet.lanAddresses.${hostName} or "127.0.0.1"}:${toString cfg.raftPort}";
      transport = "iroh-quic-lan-only";
      peers = cfg.clusterPeers;
    };
    frost_manifest = "/etc/aspen-vault/frost-custodians.json";
  };

  custodianIds = map (c: c.custodian_id) cfg.frost.custodians;
  shareIndices = map (c: c.share_index) cfg.frost.custodians;
  voterCount = builtins.length (lib.filter (p: p.voter or true) cfg.clusterPeers);
  hasTpm2Custodian = lib.any (c: c.kind == "host-tpm2") cfg.frost.custodians;
in
{
  options.onix.aspenFabric.vault = {
    enable = lib.mkEnableOption ''
      Aspen Vault Raft-replicated secrets authority with AF_UNIX SO_PEERCRED
      socket authentication and 2-of-4 FROST threshold custodian unseal
    '';

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.molten.packages.${pkgs.stdenv.hostPlatform.system}.molten-startup-source-binding;
      defaultText = lib.literalExpression "inputs.molten.packages.\${pkgs.stdenv.hostPlatform.system}.molten-startup-source-binding";
      description = ''
        Package providing `bin/aspen-vault` (from `molten-vault-shell`).
        Staged rollout note: defaults to the pinned Molten binding while
        `onix.aspenFabric.vault.enable = false` for cross-fleet evaluation
        parity; override `package` to the standalone `aspen-vault` package
        when enabling `aspen-vault.service` on live hosts.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "aspen-vault";
      description = "Dedicated unprivileged system user running `aspen-vault.service`.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "aspen-vault";
      description = "Primary group owning `aspen-vault` state.";
    };

    socketGroup = lib.mkOption {
      type = lib.types.str;
      default = "aspen-vault";
      description = "Group granted `0660` AF_UNIX SO_PEERCRED access to `/run/aspen-vault/vault.sock`.";
    };

    socketPath = lib.mkOption {
      type = lib.types.str;
      default = "/run/aspen-vault/vault.sock";
      description = "AF_UNIX socket path for local SO_PEERCRED secret lease requests.";
    };

    socketMode = lib.mkOption {
      type = lib.types.str;
      default = "0660";
      description = "Octal permissions on `/run/aspen-vault/vault.sock` (default 0660).";
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/aspen-vault";
      description = "Durable encrypted vault state directory (mode 0700).";
    };

    raftPort = lib.mkOption {
      type = lib.types.port;
      default = 9430;
      description = "Direct RFC1918 LAN UDP port for Aspen Vault Iroh QUIC Raft peer traffic.";
    };

    clusterPeers = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
      default = defaultClusterPeers;
      description = "Static always-on Raft voter cluster peer list for Aspen Vault replication.";
    };

    frost = {
      threshold = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2;
        description = "Minimum FROST custodian shares required to unseal or rotate the root KEK (2-of-4).";
      };

      custodians = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              custodian_id = lib.mkOption { type = lib.types.nonEmptyStr; };
              host = lib.mkOption { type = lib.types.nonEmptyStr; };
              kind = lib.mkOption {
                type = lib.types.enum [
                  "host-tpm2"
                  "hardware-token"
                  "offline-paper"
                ];
              };
              iroh_endpoint_id = lib.mkOption { type = lib.types.nonEmptyStr; };
              share_index = lib.mkOption { type = lib.types.ints.positive; };
            };
          }
        );
        default = defaultFrostCustodians;
        description = "FROST threshold custodian manifest (defaults to 2-of-4 across the 3 voters + operator hardware custodian).";
      };
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open `raftPort` UDP strictly on the host's direct LAN interface.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          (cfg.socketPath == "/run/aspen-vault/vault.sock" || lib.hasPrefix "/run/aspen-vault/" cfg.socketPath)
          && !(lib.hasInfix ".." cfg.socketPath);
        message = "onix.aspenFabric.vault.socketPath must live under /run/aspen-vault/ without path traversal (got ${cfg.socketPath})";
      }
      {
        assertion = cfg.socketMode == "0660" || cfg.socketMode == "0600";
        message = "onix.aspenFabric.vault.socketMode must be 0660 or 0600 (world-accessible vault sockets are forbidden)";
      }
      {
        assertion = voterCount == 3 || voterCount == 5;
        message = "onix.aspenFabric.vault: Raft cluster requires 3 or 5 always-on voters, got ${toString voterCount}";
      }
      {
        assertion = cfg.frost.threshold >= 2 && cfg.frost.threshold <= builtins.length cfg.frost.custodians;
        message = "onix.aspenFabric.vault.frost: threshold (${toString cfg.frost.threshold}) must be >= 2 and <= custodian count (${toString (builtins.length cfg.frost.custodians)})";
      }
      {
        assertion = builtins.length (lib.unique custodianIds) == builtins.length custodianIds;
        message = "onix.aspenFabric.vault.frost.custodians: custodian_id values must be unique";
      }
      {
        assertion = builtins.length (lib.unique shareIndices) == builtins.length shareIndices;
        message = "onix.aspenFabric.vault.frost.custodians: share_index values must be unique";
      }
      {
        assertion = !(lib.hasPrefix "/nix/store" cfg.stateDir) && !(lib.hasPrefix "/run/secrets" cfg.stateDir);
        message = "onix.aspenFabric.vault.stateDir must be a durable local path outside /nix/store and /run/secrets";
      }
    ];

    users.groups = lib.genAttrs (lib.unique [
      cfg.group
      cfg.socketGroup
    ]) (_: { });
    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.group;
      home = cfg.stateDir;
      description = "Aspen Vault Raft secrets authority";
    };

    environment.etc = {
      "aspen-vault/config.json".source = vaultConfigFile;
      "aspen-vault/frost-custodians.json".source = frostManifestFile;
    };

    networking.firewall.interfaces.${fleet.lanInterfaces.${hostName} or "tailscale0"}.allowedUDPPorts =
      lib.mkIf cfg.openFirewall [ cfg.raftPort ];

    systemd.tmpfiles.rules = [
      "d ${cfg.stateDir} 0700 ${cfg.user} ${cfg.group} -"
      "d /run/aspen-vault 0750 ${cfg.user} ${cfg.socketGroup} -"
    ];

    systemd.services.aspen-vault = {
      description = "Aspen Vault Raft secrets authority (AF_UNIX SO_PEERCRED + 2-of-4 FROST)";
      wantedBy = [ "multi-user.target" ];
      after = [
        "local-fs.target"
        "network-online.target"
      ];
      wants = [ "network-online.target" ];
      restartTriggers = [
        vaultConfigFile
        frostManifestFile
      ];
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = cfg.socketGroup;
        StateDirectory = "aspen-vault";
        StateDirectoryMode = "0700";
        RuntimeDirectory = "aspen-vault";
        RuntimeDirectoryMode = "0750";
        ExecStart = lib.concatStringsSep " " [
          "${cfg.package}/bin/aspen-vault"
          "serve"
          "--config /etc/aspen-vault/config.json"
          "--socket ${lib.escapeShellArg cfg.socketPath}"
          "--socket-mode ${lib.escapeShellArg cfg.socketMode}"
          "--frost-manifest /etc/aspen-vault/frost-custodians.json"
          "--state-dir ${lib.escapeShellArg cfg.stateDir}"
        ];
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 30;
        KillSignal = "SIGTERM";
        # 0027 preserves 0660 group access on /run/aspen-vault/vault.sock while
        # denying all world access; StateDirectoryMode=0700 keeps vault state private.
        UMask = "0027";
        # Hardening profile matching OnixOS minimal-TCB vault posture.
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = !hasTpm2Custodian;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        InaccessiblePaths = [ "/run/secrets" ];
        ReadWritePaths = [
          cfg.stateDir
          "/run/aspen-vault"
        ];
        MemoryDenyWriteExecute = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        RestrictRealtime = true;
        RestrictNamespaces = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
        ];
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
          "~@resources"
        ];
      }
      // lib.optionalAttrs hasTpm2Custodian {
        DevicePolicy = "closed";
        DeviceAllow = [ "/dev/tpmrm0 rw" ];
      };
    };
  };
}
