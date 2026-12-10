# 3-node Molten Raft HA voter wiring for Kiln Fleet across britton-desktop,
# aspen1, and aspen3 over Tailscale (`tailscale0`), authenticated with a
# Clan-shared cluster secret (`kiln-fleet-cluster-key`).
#
# Staging model:
#   1. Importing this module on all 3 hosts provisions the `kiln-fleet` system
#      account and the shared Clan var generator (`share = true`) immediately,
#      so `clan vars generate` can mint `vars/shared/kiln-fleet-cluster-key`
#      before cutover without opening firewall ports or restarting services.
#   2. Setting `onix.kilnFleet.cluster.enable = true` across all 3 hosts (after
#      generating the shared key and bumping `inputs.kiln-fleet` to include
#      durable Redb Raft storage + snapshot catch-up) switches all 3 voters to
#      the exact same Nix-pinned `inputs.kiln-fleet.packages.<sys>.kiln-fleet`
#      binary in `--unified --cluster-*` mode, opens TCP and Iroh QUIC UDP 9420
#      (and standby API ports: 8096 on aspen1 to avoid music-assistant:8095,
#      8095 on aspen3) strictly on `tailscale0`, and brings up the standby Raft
#      voters.
{
  config,
  inputs,
  lib,
  pkgs,
  utils,
  ...
}:
let
  fleet = import ./lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  cfg = config.onix.kilnFleet.cluster;
  hostName = config.networking.hostName;
  isCoordinator = hostName == fleet.coordinator;
  node =
    fleet.clusterNodes.${hostName} or {
      tailnetAddress = "";
      lanAddress = "";
      lanIface = "";
      raftPort = fleet.raftPort;
      apiPort = fleet.port;
    };

  generators = config.clan.core.vars.generators;
  clusterKeySecretPath = generators.${fleet.clusterKeyGenerator}.files."cluster.key".path;
  stateDir = "/var/lib/${fleet.serviceUser}";

  kilnPackages = inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system};
  kilnFleet = kilnPackages.kiln-fleet;
  herdrCore = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-core;
  json = pkgs.formats.json { };

  sortedPeerIds = lib.sort builtins.lessThan (lib.attrNames cfg.peers);
  sortedPeerApiIds = lib.sort builtins.lessThan (lib.attrNames cfg.peerApiUrls);
  allClusterAddresses = [ cfg.listen ] ++ lib.attrValues cfg.peers;
  voterCount = 1 + builtins.length sortedPeerIds;

  # Preserve systemd `%d/...` credential specifier unescaped; escape all other
  # arguments with systemd ExecStart quoting.
  formatKeyFileArg = path: if lib.hasPrefix "%d/" path then path else utils.escapeSystemdExecArg path;

  secretsKekUsesLoadCredential = cfg.secretsKekFile != null && !(lib.hasPrefix "%d/" cfg.secretsKekFile);
  secretsKekCliArg =
    if cfg.secretsKekFile == null then
      null
    else if secretsKekUsesLoadCredential then
      "%d/secrets-kek"
    else
      cfg.secretsKekFile;

  clusterCliExecArgs = lib.concatStringsSep " " (
    lib.optionals (secretsKekCliArg != null) [
      "--secrets-kek-file"
      (formatKeyFileArg secretsKekCliArg)
    ]
    ++ map utils.escapeSystemdExecArg (
      [
        "--unified"
        "--cluster-node-id"
        cfg.nodeId
        "--cluster-listen"
        cfg.listen
      ]
      ++ lib.concatMap (peerId: [
        "--cluster-peer"
        "${peerId}=${cfg.peers.${peerId}}"
      ]) sortedPeerIds
      ++ lib.concatMap (peerId: [
        "--cluster-peer-api"
        "${peerId}=${cfg.peerApiUrls.${peerId}}"
      ]) sortedPeerApiIds
    )
    ++ [
      "--cluster-key-file"
      (formatKeyFileArg cfg.keyFile)
    ]
    ++ lib.optionals (cfg.passStateDir && cfg.stateDir != null) (
      map utils.escapeSystemdExecArg [
        "--cluster-state-dir"
        cfg.stateDir
      ]
    )
    ++ lib.optionals (cfg.tickMs != null) (
      map utils.escapeSystemdExecArg [
        "--cluster-tick-ms"
        (toString cfg.tickMs)
      ]
    )
    ++ lib.optionals (cfg.preferredLeader != null) (
      map utils.escapeSystemdExecArg [
        "--cluster-preferred-leader"
        cfg.preferredLeader
      ]
    )
    ++ lib.optional cfg.bootstrap (utils.escapeSystemdExecArg "--cluster-bootstrap")
  );

  # Standby voter configuration (aspen1 / aspen3): participates in Raft quorum,
  # replicates the full SQLite control-plane state, and serves the Tailscale
  # HTTP API on failover without running duplicate dispatch/swarm/cairn loops.
  standbyEnrollment = json.generate "kiln-fleet-standby-enrollment.json" {
    repositories = lib.unique (map lib.toLower fleet.allEnrolledRepositories);
    actors = fleet.enrolledActors;
  };

  standbyInventory = json.generate "kiln-fleet-standby-inventory.json" {
    schema = "kiln.fleet-inventory.v1";
    backend = "hc";
    executable = "${herdrCore}/bin/hc";
    session = fleet.herdrSession;
    environment = {
      home = stateDir;
      path = "/run/current-system/sw/bin";
    };
    machines = map (machine: {
      label = machine;
      herdr_machine = null;
      ssh_target = fleet.sshTargets.${machine};
      worktree_root = fleet.worktreeRoot machine;
      repositories = { };
      agents = [ ];
    }) fleet.agentHosts;
  };

  standbyFleetConfigUnchecked = json.generate "kiln-fleet-standby-${hostName}-unchecked.json" {
    schema = "kiln.fleet.v1";
    machine = hostName;
    console_url = fleet.consoleUrl;
    listen = [
      "127.0.0.1:${toString node.apiPort}"
    ];
    transport_policy = "iroh_only";
    iroh_listen = true;
    iroh_bind_addr = "${node.lanAddress}:${toString fleet.irohRpcPort}";
    iroh_secret_key_path = "${stateDir}/iroh-secret.key";
    iroh_peers = fleet.irohPeers;
    inherit (fleet) peers;
    operators = [ fleet.coordinator ];
    authority_operator = fleet.user;
    tailscale = lib.getExe pkgs.tailscale;
    implementer = {
      database = "${stateDir}/implementation.sqlite";
      enrollment = "${standbyEnrollment}";
    };
    inventory = "${standbyInventory}";
    decision_group = "bots.general";
    dispatch = {
      enabled = false;
      kinds = [ ];
    };
  };

  standbyFleetConfig = pkgs.runCommand "kiln-fleet-standby-${hostName}.json" { } ''
    ${lib.getExe kilnFleet} check-config \
      --config ${standbyFleetConfigUnchecked} \
      --inventory ${standbyInventory} \
      --enrollment ${standbyEnrollment} \
      --skip-path-existence
    cp ${standbyFleetConfigUnchecked} "$out"
  '';
in
{
  options.onix.kilnFleet.cluster = {
    enable = lib.mkEnableOption ''
      3-node Molten Raft HA consensus for `kiln-fleet run --unified` across
      britton-desktop, aspen1, and aspen3. Keep disabled until
      `clan vars generate` provisions `kiln-fleet-cluster-key` and
      `inputs.kiln-fleet` includes durable Raft state + snapshot catch-up
    '';

    nodeId = lib.mkOption {
      type = lib.types.str;
      default = hostName;
      description = "Static Molten Raft voter node ID for this host.";
    };

    listen = lib.mkOption {
      type = lib.types.str;
      default = "${node.lanAddress}:${toString node.raftPort}";
      description = "Direct RFC1918 LAN IPv4 `host:port` bind address for Molten Raft peer RPC.";
    };

    peers = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = fleet.clusterPeersFor hostName;
      description = "Map of peer Raft voter nodeId to Tailscale `host:port` address.";
    };

    peerApiUrls = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = fleet.clusterPeerApiUrlsFor hostName;
      description = "Map of peer Raft voter nodeId to Tailscale HTTP API base URL (`http://<tailnet-ip>:<apiPort>`) for transparent follower-to-leader forwarding.";
    };

    keyFile = lib.mkOption {
      type = lib.types.str;
      default = "%d/cluster-key";
      description = ''
        Cluster key file path passed to `--cluster-key-file`. Defaults to the
        systemd `LoadCredential=` regular non-symlink file (`%d/cluster-key`),
        which satisfies `load_cluster_key()` without copying the secret out of
        systemd's credential mount.
      '';
    };

    secretsKekFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Optional non-store absolute path (or systemd credential path `%d/...`)
        to the 32-byte raw or 64-hex Cluster KEK for Kiln Raft Secret Authority.
        When set to an absolute path, systemd mounts it via
        `LoadCredential=secrets-kek:<path>` and passes
        `--secrets-kek-file %d/secrets-kek` to `kiln-fleet run --unified`
        (satisfying `load_kek_file()`'s non-symlink check). When set to `%d/...`,
        passes `--secrets-kek-file <path>` verbatim.
      '';
    };

    stateDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "${stateDir}/raft-state";
      description = "Durable Redb Raft hard-state, log, and snapshot storage directory.";
    };

    passStateDir = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Pass `--cluster-state-dir` to `kiln-fleet run --unified` (requires
        Phase 4 Track 1 in `inputs.kiln-fleet`).
      '';
    };

    bootstrap = lib.mkOption {
      type = lib.types.bool;
      default = isCoordinator;
      description = ''
        Pass `--cluster-bootstrap` to designate this voter as the single
        genesis seed node (defaults to `true` on `britton-desktop`, `false` on
        standby followers `aspen1` and `aspen3`). Safe and idempotent across
        restarts once durable Raft state has persisted its genesis snapshot.
      '';
    };

    tickMs = lib.mkOption {
      type = lib.types.nullOr (lib.types.ints.between 10 2000);
      default = 150;
      description = ''
        Raft tick interval in milliseconds passed to `--cluster-tick-ms`.
        150ms gives a 300ms heartbeat and 900ms-1800ms election timeout on the
        preferred leader, avoiding spurious elections over Tailscale + ZFS fsync
        while preserving <2s failover.
      '';
    };

    preferredLeader = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = fleet.coordinator;
      description = ''
        Preferred Raft leader node ID passed to `--cluster-preferred-leader`.
        Non-preferred standby leaders cleanly transfer leadership back once the
        preferred coordinator catches up, keeping autonomous dispatch active.
      '';
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        When `enable = true`, open the Raft peer TCP and Iroh QUIC UDP port
        (9420) — and standby HTTP API port on non-coordinator voters — strictly
        on `tailscale0`, never on LAN or public interfaces.
      '';
    };
  };

  config = {
    assertions = [
      {
        assertion = builtins.hasAttr hostName fleet.clusterNodes;
        message = "modules/kiln-fleet/cluster.nix: host '${hostName}' is not declared in modules/kiln-fleet/lib.nix clusterNodes";
      }
      {
        assertion = voterCount == 3 || voterCount == 5;
        message = "modules/kiln-fleet/cluster.nix: Molten Raft requires 3 or 5 static voters, got ${toString voterCount}";
      }
      {
        assertion = cfg.nodeId != "" && !(builtins.hasAttr cfg.nodeId cfg.peers);
        message = "modules/kiln-fleet/cluster.nix: nodeId '${cfg.nodeId}' must be non-empty and absent from peers";
      }
      {
        assertion = lib.all (
          addr:
          lib.hasPrefix "192.168." addr
          || lib.hasPrefix "10." addr
          || lib.hasPrefix "100." addr
        ) allClusterAddresses;
        message = "modules/kiln-fleet/cluster.nix: every Raft listen/peer address must be a private LAN (192.168.*/10.*) or Tailscale (100.*) IPv4 address";
      }
      {
        assertion = builtins.length (lib.unique allClusterAddresses) == builtins.length allClusterAddresses;
        message = "modules/kiln-fleet/cluster.nix: Raft listen and peer addresses must all be distinct";
      }
      {
        assertion = lib.hasPrefix "/" cfg.keyFile || lib.hasPrefix "%d/" cfg.keyFile;
        message = "modules/kiln-fleet/cluster.nix: keyFile must be an absolute path or a systemd credential path (%d/...)";
      }
      {
        assertion =
          cfg.secretsKekFile == null
          || (
            (lib.hasPrefix "/" cfg.secretsKekFile || lib.hasPrefix "%d/" cfg.secretsKekFile)
            && !(lib.hasPrefix "/nix/store/" cfg.secretsKekFile)
            && !(lib.hasInfix ".." cfg.secretsKekFile)
          );
        message = "modules/kiln-fleet/cluster.nix: secretsKekFile must be null, a non-store absolute path without '..', or a systemd credential path (%d/...)";
      }
      {
        assertion = cfg.stateDir == null || lib.hasPrefix "/" cfg.stateDir;
        message = "modules/kiln-fleet/cluster.nix: stateDir must be null or an absolute path";
      }
      {
        assertion = !cfg.bootstrap || isCoordinator;
        message = "modules/kiln-fleet/cluster.nix: onix.kilnFleet.cluster.bootstrap may only be true on the designated seed coordinator (${fleet.coordinator}), not '${hostName}'";
      }
      {
        assertion = !cfg.enable || fleet.clusterKeyGenerated;
        message = "modules/kiln-fleet/cluster.nix: onix.kilnFleet.cluster.enable is true on ${hostName}, but shared Clan var `${fleet.clusterKeyGenerator}` has not been generated yet (vars/shared/${fleet.clusterKeyGenerator}/cluster.key/secret). Run `clan vars generate` first.";
      }
      {
        assertion = lib.all (id: builtins.hasAttr id cfg.peers) sortedPeerApiIds;
        message = "modules/kiln-fleet/cluster.nix: every peerApiUrls key must correspond to a declared Raft peer";
      }
      {
        assertion = lib.all (
          url: lib.hasPrefix "iroh://" url || lib.hasPrefix "http://100." url
        ) (lib.attrValues cfg.peerApiUrls);
        message = "modules/kiln-fleet/cluster.nix: every peerApiUrls value must be an iroh:// or Tailscale CGNAT (http://100.*) URL";
      }
      {
        assertion =
          cfg.preferredLeader == null
          || cfg.preferredLeader == cfg.nodeId
          || builtins.hasAttr cfg.preferredLeader cfg.peers;
        message = "modules/kiln-fleet/cluster.nix: preferredLeader must be null, nodeId, or a declared Raft peer";
      }
    ];

    # Provision the unprivileged kiln-fleet account on all 3 voters (merges
    # cleanly with modules/kiln-fleet/coordinator.nix on britton-desktop).
    users.users.${fleet.serviceUser} = {
      isSystemUser = lib.mkDefault true;
      group = lib.mkDefault fleet.serviceUser;
      home = lib.mkDefault stateDir;
      description = lib.mkDefault "Kiln fleet orchestration";
    };
    users.groups.${fleet.serviceUser} = { };

    # Shared 32-byte (64-hex) cluster frame-authentication secret provisioned
    # across britton-desktop, aspen1, and aspen3 via Clan shared vars.
    # Shared generators must match across every machine apart from file ownership/mode.
    # Only attach `restartUnits` when `cluster.enable` is true so generating the
    # secret pre-cutover neither tries to start a non-existent unit on aspens nor
    # performs an unplanned restart of the live single-node coordinator.
    clan.core.vars.generators.${fleet.clusterKeyGenerator} = {
      share = true;
      files."cluster.key" = {
        secret = true;
        deploy = true;
        owner = fleet.serviceUser;
        group = fleet.serviceUser;
        mode = "0400";
        restartUnits = lib.optional cfg.enable "kiln-fleet.service";
      };
      runtimeInputs = [ pkgs.openssl ];
      script = ''
        openssl rand -hex ${toString fleet.clusterKeyRawBytes} > "$out/cluster.key"
      '';
    };

    # Expose Raft peer RPC (TCP + Iroh QUIC UDP 9420) and Iroh RPC (UDP 9421)
    # on direct LAN (zero Tailscale dependency); HTTP API stays loopback-only.
    networking.firewall.interfaces.${node.lanIface} = {
      allowedTCPPorts = lib.mkIf (cfg.enable && cfg.openFirewall) [ node.raftPort ];
      allowedUDPPorts = lib.mkIf (cfg.enable && cfg.openFirewall) (
        [ node.raftPort ] ++ lib.optional (!isCoordinator) fleet.irohRpcPort
      );
    };

    # Standby Raft voter service on aspen1 and aspen3 (britton-desktop owns its
    # full coordinator service in modules/kiln-fleet/coordinator.nix, which also
    # pins to the identical `kilnFleet` binary and matching `--unified --cluster-*`
    # flags when `cluster.enable` is true).
    systemd.services.kiln-fleet = lib.mkIf (!isCoordinator && cfg.enable) {
      description = "Kiln fleet HA Raft standby voter (${hostName})";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
      ];
      wants = [
        "network-online.target"
      ];
      unitConfig.StartLimitIntervalSec = 0;
      restartTriggers = [
        kilnFleet
        standbyFleetConfig
      ];
      path = [
        pkgs.coreutils
        pkgs.iproute2
      ];
      environment = {
        MALLOC_ARENA_MAX = "1";
        MALLOC_MMAP_THRESHOLD_ = "65536";
        MALLOC_TRIM_THRESHOLD_ = "131072";
      };
      serviceConfig = {
        Type = "simple";
        User = fleet.serviceUser;
        Group = fleet.serviceUser;
        StateDirectory = fleet.serviceUser;
        StateDirectoryMode = "0711";
        LoadCredential = [
          "cluster-key:${clusterKeySecretPath}"
        ] ++ lib.optional secretsKekUsesLoadCredential "secrets-kek:${cfg.secretsKekFile}";
        UMask = "0077";
        NoNewPrivileges = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        ExecStartPre = pkgs.writeShellScript "kiln-fleet-standby-prepare" ''
          set -eu
          ${lib.optionalString (cfg.stateDir != null) ''
            ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg cfg.stateDir}
          ''}
          ${lib.getExe kilnFleet} check-config --config ${standbyFleetConfig}
          for _ in $(${pkgs.coreutils}/bin/seq 1 30); do
            ${pkgs.iproute2}/bin/ip -4 addr show | ${pkgs.gnugrep}/bin/grep -Fq '${node.lanAddress}/' && break
            ${pkgs.coreutils}/bin/sleep 1
          done
        '';
        ExecStart = "${lib.getExe kilnFleet} run --config ${utils.escapeSystemdExecArg "${standbyFleetConfig}"} ${clusterCliExecArgs}";
        KillSignal = "SIGTERM";
        TimeoutStopSec = "30s";
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}
