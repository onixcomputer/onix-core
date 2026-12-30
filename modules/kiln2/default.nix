# Declarative NixOS module for the Wave 20.1 Mantle-native `kiln2` production
# cluster stack: `molten-fabric`, `aspen-vault`, `kiln2` (`--cluster onix-prod`),
# and `kiln2-cas-quic` (persistent Ed25519 QUIC FastCDC delta CAS).
#
# Invariants enforced at evaluation time via NixOS assertions:
# - Static musl binaries (`kiln2`, `moltenStoreBin`, `mantleStoreBin`, `aspenVault`)
#   and embedded Web Cockpit assets live exclusively under `/mantle/store/...`
#   (zero `/nix/store/` runtime references in unit ExecStart or ReadOnlyPaths).
# - Pure-Iroh Wave 20.1 Raft + Ctrl transport (`--iroh-secret-key-file`,
#   `--iroh-bind`, `--iroh-peer`, `--cas-dir`, `--auto-elect-timeout-ms`,
#   `--local-write-token-file`) with ZERO plaintext `:8097` replication listener
#   required when Iroh peers are configured, plus declarative
#   `/etc/kiln2/iroh-raft-peers.json` and `/etc/kiln2/cas-quic-peers.json`.
# - Zero local SQLite: `kiln2` boots strictly from durable Redb (`--redb-db-path`
#   / `--redb-snapshot-path`) with explicit Raft `--role` (`leader` | `follower` |
#   `witness`), mutual-auth Iroh QUIC `--fabric-peer` / `--iroh-peer`, comma-separated
#   multi-peer `--peer-trust-root`, `--local-node-id`, HMAC-SHA256 webhook verification
#   (`--github-webhook-secret-path`), and static Web Cockpit (`--cockpit-web-dir`).
# - `molten-fabric` enforces Ed25519 `source-gate-trust.json` startup gating and pure
#   Nushell service lifecycle scripts (zero POSIX `/bin/sh` or Python glue).
# - Explicit `bindMode` selector switches between direct-LAN (`192.168.1.0/24`) and
#   roaming Tailscale CGNAT (`100.*`) binds, with zero wildcard `0.0.0.0` listeners.
# - Strict systemd sandboxing (`NRestarts=0` hardening: `NoNewPrivileges`,
#   `PrivateDevices`, `PrivateTmp`, `ProtectHome`, `ProtectSystem=strict`, `UMask=0077`).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.kiln2Cluster;
  json = pkgs.formats.json { };

  # Canonical 5-node Onix fleet directory (Iroh Ed25519 endpoint IDs, home LAN
  # `192.168.1.0/24` addresses, and Tailscale CGNAT fallback addresses).
  fleetDirectory = {
    britton-desktop = {
      irohEndpointId = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5";
      irohRaftEndpointId = "a03bf4cc024f3c89f4a5b70dfeaca779c75e4536e54614292b97dd0f2c45eeb9";
      lanAddress = "192.168.1.252";
      tailscaleAddress = "100.110.43.11";
      defaultFabricPeerHost = "aspen3";
      defaultTrustedSourceGatePubkeys = [
        "791690b59e613b4bfd3bd17120bf106b824d37fd0cb67f4265180c225f316e1a"
      ];
      isNixOsClusterNode = true;
    };
    aspen1 = {
      irohEndpointId = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94";
      irohRaftEndpointId = null;
      lanAddress = "192.168.1.239";
      tailscaleAddress = "100.100.103.95";
      defaultFabricPeerHost = "britton-desktop";
      defaultTrustedSourceGatePubkeys = [ ];
      isNixOsClusterNode = true;
    };
    aspen2 = {
      irohEndpointId = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa";
      irohRaftEndpointId = null;
      lanAddress = "192.168.1.130";
      tailscaleAddress = "100.82.25.30";
      defaultFabricPeerHost = "britton-desktop";
      defaultTrustedSourceGatePubkeys = [ ];
      isNixOsClusterNode = true;
    };
    aspen3 = {
      irohEndpointId = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b";
      irohRaftEndpointId = "20193240b0f3f753edb7414c24b6419b74dcdfe89c8ecb47962e29bae32ff7bc";
      lanAddress = "192.168.1.132";
      tailscaleAddress = "100.108.13.4";
      defaultFabricPeerHost = "britton-desktop";
      defaultTrustedSourceGatePubkeys = [
        "fdefe85311d2294f18ed9bafb6efdcd39b0b9f4b2a82b37476346b274de5ce9f"
      ];
      isNixOsClusterNode = true;
    };
    britton-mac-pro = {
      irohEndpointId = "9d8990824c42f3bd230c210d04ecb348d9b8895ee119623a99a84cda0d90c846";
      irohRaftEndpointId = null;
      lanAddress = "192.168.1.52";
      tailscaleAddress = "100.106.23.67";
      defaultFabricPeerHost = "britton-desktop";
      defaultTrustedSourceGatePubkeys = [ ];
      isNixOsClusterNode = false;
    };
  };

  nixOsHostPresets = lib.filterAttrs (_: entry: entry.isNixOsClusterNode) fleetDirectory;

  detectedHostPreset =
    if cfg.hostPreset != null then
      nixOsHostPresets.${cfg.hostPreset}
    else if builtins.hasAttr config.networking.hostName nixOsHostPresets then
      nixOsHostPresets.${config.networking.hostName}
    else
      null;

  effectiveHostName =
    if cfg.hostPreset != null then cfg.hostPreset else config.networking.hostName;

  resolveHostAddress =
    entry: mode:
    if mode == "direct-lan" then entry.lanAddress else entry.tailscaleAddress;

  selectedLocalBindAddress =
    if cfg.bindAddressOverride != null then
      cfg.bindAddressOverride
    else if detectedHostPreset != null then
      resolveHostAddress detectedHostPreset cfg.bindMode
    else
      "127.0.0.1";

  selectedLocalNodeId =
    if cfg.localNodeId != null then
      cfg.localNodeId
    else if detectedHostPreset != null then
      detectedHostPreset.irohEndpointId
    else
      "";

  selectedFabricPeerHost =
    if cfg.fabricPeerHost != null then
      cfg.fabricPeerHost
    else if detectedHostPreset != null then
      detectedHostPreset.defaultFabricPeerHost
    else
      "britton-desktop";

  selectedFabricPeerEntry = fleetDirectory.${selectedFabricPeerHost} or null;

  selectedPeerBindMode =
    if cfg.fabricPeerBindMode != null then cfg.fabricPeerBindMode else cfg.bindMode;

  selectedPeerAddress =
    if cfg.fabricPeerAddressOverride != null then
      cfg.fabricPeerAddressOverride
    else if selectedFabricPeerEntry != null then
      resolveHostAddress selectedFabricPeerEntry selectedPeerBindMode
    else
      "";

  selectedPeerTrustRoot =
    if cfg.peerTrustRoot != null then
      cfg.peerTrustRoot
    else if selectedFabricPeerEntry != null then
      selectedFabricPeerEntry.irohEndpointId
    else
      "";

  selectedFabricPeerUri =
    if cfg.fabricPeerUri != null then
      cfg.fabricPeerUri
    else
      "iroh://${selectedPeerTrustRoot}@${selectedPeerAddress}:${toString cfg.moltenFabric.irohPort}";

  selectedVaultIrohBindAddress =
    if cfg.aspenVault.irohBindAddress != null then
      cfg.aspenVault.irohBindAddress
    else
      selectedLocalBindAddress;

  selectedFabricIrohBindAddress =
    if cfg.moltenFabric.irohBindAddress != null then
      cfg.moltenFabric.irohBindAddress
    else
      selectedLocalBindAddress;

  selectedTrustedSourceGatePubkeys =
    if cfg.moltenFabric.trustedSourceGatePubkeys != [ ] then
      cfg.moltenFabric.trustedSourceGatePubkeys
    else if detectedHostPreset != null then
      detectedHostPreset.defaultTrustedSourceGatePubkeys
    else
      [ ];

  mantleStoreDirOf = binPath: builtins.dirOf (builtins.dirOf binPath);

  kiln2StoreDir = mantleStoreDirOf cfg.binaries.kiln2;
  moltenStoreDir = mantleStoreDirOf cfg.binaries.molten;
  mantleStoreDir =
    if cfg.mantleStoreBin != null then mantleStoreDirOf cfg.mantleStoreBin else null;
  aspenVaultStoreDir = mantleStoreDirOf cfg.binaries.aspenVault;
  nushellStoreDir = mantleStoreDirOf cfg.binaries.nushell;

  selectedCasQuicListen =
    if cfg.casQuic.listen != null then
      cfg.casQuic.listen
    else
      "${selectedLocalBindAddress}:${toString cfg.casQuic.port}";

  isMantleStorePath = path: lib.hasPrefix "/mantle/store/" path && !(lib.hasInfix "/nix/store/" path);
  isHex64 = s: builtins.match "^[0-9a-f]{64}$" s != null;
  isIrohPeerSpec = s: builtins.match "^[0-9a-f]{64}@.+:[0-9]+$" s != null;
  isPeerTrustRootCsv =
    s:
    let
      parts = builtins.filter (p: p != "") (map lib.strings.trim (lib.splitString "," s));
    in
    parts != [ ] && builtins.all isHex64 parts;
  isDirectLanIpv4 = addr: lib.hasPrefix "192.168.1." addr;
  isTailscaleIpv4 = addr: lib.hasPrefix "100." addr;
  isSqliteLikePath =
    p:
    lib.hasSuffix ".sqlite" p
    || lib.hasSuffix ".sqlite3" p
    || lib.hasSuffix ".db" p
    || lib.hasInfix "sqlite" (lib.toLower p);

  peerMapPeers = builtins.listToAttrs (
    lib.mapAttrsToList (hostName: entry: {
      name = entry.irohEndpointId;
      value = hostName;
    }) fleetDirectory
  );

  peerMapJson = json.generate "aspen-vault-peer-map.json" {
    peers = peerMapPeers;
  };

  defaultIrohRaftPeers = lib.mapAttrs (
    hostName: entry:
    let
      peerIp = resolveHostAddress entry selectedPeerBindMode;
    in
    {
      host = hostName;
      addr = "${peerIp}:${toString cfg.irohRaftPort}";
      iroh_raft_addr = "${peerIp}:${toString cfg.irohRaftPort}";
      endpoint_id = entry.irohRaftEndpointId;
      iroh_endpoint_id = entry.irohRaftEndpointId;
      cas_quic_addr = "${peerIp}:${toString cfg.casQuic.port}";
    }
  ) (lib.filterAttrs (_: entry: entry.irohRaftEndpointId != null) fleetDirectory);

  effectiveIrohRaftPeers =
    if cfg.irohRaftPeers != { } then
      lib.mapAttrs (hostName: p: {
        host = if p.host != null then p.host else hostName;
        addr = p.addr;
        iroh_raft_addr = p.addr;
        endpoint_id = p.endpointId;
        iroh_endpoint_id = p.endpointId;
        cas_quic_addr = p.casQuicAddr;
      }) cfg.irohRaftPeers
    else
      defaultIrohRaftPeers;

  irohRaftPeersJson = json.generate "kiln2-iroh-raft-peers.json" {
    schema = "kiln2.iroh-raft-peers.v1";
    transport = "iroh-1.5-quic";
    raft_alpn = "/onix/kiln2-raft/1";
    ctrl_alpn = "/onix/kiln2-ctrl/1";
    port = cfg.irohRaftPort;
    peers = effectiveIrohRaftPeers;
  };

  defaultCasQuicPeers = lib.mapAttrs (
    hostName: entry:
    let
      peerIp = resolveHostAddress entry selectedPeerBindMode;
    in
    {
      host = hostName;
      addr = "${peerIp}:${toString cfg.casQuic.port}";
      endpoint_id = entry.irohRaftEndpointId;
      store_dir = cfg.casQuic.storeDir;
    }
  ) (lib.filterAttrs (_: entry: entry.irohRaftEndpointId != null) fleetDirectory);

  effectiveCasQuicPeers =
    if cfg.casQuic.peers != { } then
      lib.mapAttrs (hostName: p: {
        host = if p.host != null then p.host else hostName;
        addr = p.addr;
        endpoint_id = p.endpointId;
        store_dir = p.storeDir;
      }) cfg.casQuic.peers
    else
      defaultCasQuicPeers;

  casQuicPeersJson = json.generate "kiln2-cas-quic-peers.json" {
    schema = "kiln2.cas-quic-peers.v1";
    transport = "quic";
    alpn = "/onix/mantle-delta/1";
    port = cfg.casQuic.port;
    max_payload_bytes = cfg.casQuic.maxPayloadBytes;
    peers = effectiveCasQuicPeers;
  };

  hasPureIrohConfig = cfg.irohSecretKeyFile != null || cfg.irohPeers != [ ] || cfg.irohRaftPeers != { };

  trustedSourceGatePubkeysJson = json.generate "molten-trusted-source-gate-pubkeys.json" {
    schema = "molten-trusted-source-gate-pubkeys-v1";
    ed25519_public_keys = selectedTrustedSourceGatePubkeys;
  };

  # Pure-Nushell loop runner for `molten-fabric.service` (zero POSIX `/bin/sh`).
  fabricServeNuText = ''
    let state_dir = "${cfg.moltenFabric.stateDir}"
    let evidence_dir = "${cfg.moltenFabric.stateDir}/evidence"
    let stop_file = "${cfg.moltenFabric.stateDir}/stop"
    mkdir $evidence_dir
    if ($stop_file | path exists) { rm $stop_file }
    while not ($stop_file | path exists) {
      let res = (do {
        ^${cfg.binaries.molten} node serve --state-root $state_dir --max-ticks ${toString cfg.moltenFabric.maxTicks} --tick-interval-ms ${toString cfg.moltenFabric.tickIntervalMs} --stop-marker stop --live-iroh --live-bind ${selectedFabricIrohBindAddress}:${toString cfg.moltenFabric.irohPort} --live-max-events ${toString cfg.moltenFabric.liveMaxEvents} --live-event-timeout-ms ${toString cfg.moltenFabric.liveEventTimeoutMs} --max-requests-per-tick ${toString cfg.moltenFabric.maxRequestsPerTick} --live-ticket-out ${cfg.moltenFabric.stateDir}/live-ticket.preserves --receipt-out ${cfg.moltenFabric.stateDir}/evidence/service.preserves
      } | complete)
      if ($res.stdout | is-not-empty) { print -n $res.stdout }
      if ($res.stderr | is-not-empty) { print -e -n $res.stderr }
      if $res.exit_code != 0 {
        if ($stop_file | path exists) { exit 0 }
        exit $res.exit_code
      }
    }
  '';

  kiln2ExecArgs =
    [
      cfg.binaries.kiln2
      "--cluster"
      cfg.clusterId
    ]
    ++ lib.optionals (!cfg.shadowReadonly && selectedFabricPeerUri != "") [
      "--fabric-peer"
      selectedFabricPeerUri
    ]
    ++ lib.optionals (cfg.aspenEndpoint != null) [
      "--aspen-endpoint"
      cfg.aspenEndpoint
    ]
    ++ lib.optionals (cfg.latticeEndpoint != null) [
      "--lattice-endpoint"
      cfg.latticeEndpoint
    ]
    ++ [
      "fleet-serve"
      "--bind"
      cfg.httpBind
    ]
    ++ lib.optionals (cfg.irohSecretKeyFile != null) [
      "--iroh-secret-key-file"
      cfg.irohSecretKeyFile
    ]
    ++ lib.optionals (cfg.irohBind != null) [
      "--iroh-bind"
      cfg.irohBind
    ]
    ++ lib.concatMap (peer: [
      "--iroh-peer"
      peer
    ]) (lib.optionals (!cfg.shadowReadonly) cfg.irohPeers)
    ++ lib.optionals (cfg.replicationBind != null && !cfg.shadowReadonly) [
      "--replication-bind"
      cfg.replicationBind
    ]
    ++ lib.concatMap (peer: [
      "--replication-peer"
      peer
    ]) (lib.optionals (!cfg.shadowReadonly) cfg.replicationPeers)
    ++ lib.optionals (!cfg.shadowReadonly) [
      "--role"
      cfg.role
    ]
    ++ [
      "--generation"
      (toString cfg.generation)
      "--max-requests"
      (toString cfg.maxRequests)
    ]
    ++ lib.optionals (cfg.autoElectTimeoutMs > 0 && !cfg.shadowReadonly) [
      "--auto-elect-timeout-ms"
      (toString cfg.autoElectTimeoutMs)
    ]
    ++ lib.optionals (cfg.redbDbPath != null) [
      "--redb-db-path"
      cfg.redbDbPath
    ]
    ++ [
      "--redb-snapshot-path"
      cfg.redbSnapshotPath
    ]
    ++ lib.optionals cfg.shadowReadonly [
      "--shadow-readonly"
    ]
    ++ lib.optionals (!cfg.shadowReadonly) [
      "--peer-trust-root"
      selectedPeerTrustRoot
      "--local-node-id"
      selectedLocalNodeId
    ]
    ++ lib.optionals (cfg.leadershipTransferPath != null) [
      "--leadership-transfer-path"
      cfg.leadershipTransferPath
    ]
    ++ lib.optionals (cfg.githubWebhookSecretPath != null && !cfg.shadowReadonly) [
      "--github-webhook-secret-path"
      cfg.githubWebhookSecretPath
    ]
    ++ lib.optionals (cfg.localWriteTokenFile != null && !cfg.shadowReadonly) [
      "--local-write-token-file"
      cfg.localWriteTokenFile
    ]
    ++ lib.optionals (cfg.casDir != null) [
      "--cas-dir"
      cfg.casDir
    ]
    ++ lib.optionals (cfg.cockpitWebDir != null) [
      "--cockpit-web-dir"
      cfg.cockpitWebDir
    ];

  kiln2ReadOnlyPaths = lib.unique (
    [
      kiln2StoreDir
    ]
    ++ lib.optionals (cfg.cockpitWebDir != null) [
      cfg.cockpitWebDir
    ]
    ++ lib.optionals (cfg.githubWebhookSecretPath != null && !cfg.shadowReadonly) [
      (builtins.dirOf cfg.githubWebhookSecretPath)
    ]
    ++ lib.optionals (cfg.irohSecretKeyFile != null) [
      (builtins.dirOf cfg.irohSecretKeyFile)
    ]
    ++ lib.optionals (cfg.localWriteTokenFile != null && !cfg.shadowReadonly) [
      (builtins.dirOf cfg.localWriteTokenFile)
    ]
  );

  kiln2ReadWritePaths = lib.unique (
    [
      cfg.stateDir
    ]
    ++ lib.optionals (cfg.casDir != null && !(lib.hasPrefix "${cfg.stateDir}/" cfg.casDir) && cfg.casDir != cfg.stateDir) [
      cfg.casDir
    ]
  );

  # Common NRestarts=0 strict sandboxing shared across all three longrun units.
  strictServiceHardening = {
    NoNewPrivileges = true;
    PrivateDevices = true;
    PrivateTmp = true;
    ProtectHome = true;
    ProtectSystem = "strict";
    RestrictSUIDSGID = true;
    LockPersonality = true;
    UMask = "0077";
  };
in
{
  options.services.kiln2Cluster = {
    enable = lib.mkEnableOption "Mantle-native kiln2 production cluster stack (molten-fabric, aspen-vault, kiln2)";

    hostPreset = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.enum [
          "britton-desktop"
          "aspen1"
          "aspen2"
          "aspen3"
        ]
      );
      default = null;
      description = ''
        Optional explicit NixOS host preset selecting the node's Iroh endpoint ID,
        home LAN (`192.168.1.0/24`) address, Tailscale address, and default mutual-auth
        fabric peer. When `null`, auto-selects from `config.networking.hostName`.
      '';
    };

    bindMode = lib.mkOption {
      type = lib.types.enum [
        "direct-lan"
        "roaming"
      ];
      default = "direct-lan";
      description = ''
        Network underlay selector for `molten-fabric` (`:9444`) and `aspen-vault` (`:8444`).
        - `"direct-lan"` binds strictly to the host's home LAN `192.168.1.0/24` IPv4.
        - `"roaming"` binds to the host's Tailscale `100.*` IPv4 (or explicit override).
      '';
    };

    bindAddressOverride = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional explicit IPv4 override for local Iroh binds (never `0.0.0.0`).";
    };

    clusterId = lib.mkOption {
      type = lib.types.str;
      default = "onix-prod";
      description = "Cluster identifier passed to `kiln2 --cluster` (`onix-prod` in live mode, `shadow-*` in shadow mode).";
    };

    shadowReadonly = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Run `kiln2 fleet-serve --shadow-readonly` against a `shadow-*` cluster ID with zero write authority.";
    };

    role = lib.mkOption {
      type = lib.types.enum [
        "leader"
        "follower"
        "witness"
      ];
      default = "leader";
      description = ''
        Wave 15 Raft consensus role passed to `kiln2 fleet-serve --role`:
        - `"leader"`: accepts write mutations, webhooks, and replicates deltas to peers.
        - `"follower"`: rejects direct writes with `503 not_leader`, applies leader log deltas, and participates in elections.
        - `"witness"`: lightweight 3rd-voter tie-breaker for Raft elections and log catch-up without serving writes.
      '';
    };

    httpBind = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:8096";
      description = "Loopback HTTP bind address for `kiln2 fleet-serve`.";
    };

    replicationBind = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional non-wildcard IPv4:port bind for Raft replication HTTP listener (`--replication-bind`, e.g. `100.110.43.11:8097`).";
    };

    replicationPeers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Optional legacy Raft replication peer `host:port` endpoints passed via repeatable `--replication-peer` (zero plaintext `:8097` required when `irohPeers` are configured).";
    };

    irohSecretKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Host-provisioned Ed25519 Iroh Raft/Ctrl secret key path passed to `--iroh-secret-key-file` (e.g. `/etc/kiln2/iroh-raft.key`, outside `/nix/store/`).";
    };

    irohBind = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Non-wildcard IPv4:port UDP bind for pure-Iroh Raft + Ctrl QUIC transport (`--iroh-bind`, e.g. `100.110.43.11:9456`).";
    };

    irohPeers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Mutual-Ed25519 Iroh Raft/Ctrl peer specs (`<64-hex>@<ip>:<port>`) passed via repeatable `--iroh-peer`; replaces plaintext `:8097`.";
    };

    irohRaftPort = lib.mkOption {
      type = lib.types.port;
      default = 9456;
      description = "UDP port for pure-Iroh Raft/Ctrl QUIC transport (`/onix/kiln2-raft/1`, `/onix/kiln2-ctrl/1`) recorded in `/etc/kiln2/iroh-raft-peers.json` and firewall rules.";
    };

    irohRaftPeers = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            host = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Optional host name override (defaults to attribute name).";
            };
            addr = lib.mkOption {
              type = lib.types.str;
              description = "Peer Iroh Raft/Ctrl socket address (`<ip>:<port>`).";
            };
            endpointId = lib.mkOption {
              type = lib.types.str;
              description = "Peer 64-hex Ed25519 Iroh endpoint ID.";
            };
            casQuicAddr = lib.mkOption {
              type = lib.types.str;
              description = "Peer persistent CAS QUIC socket address (`<ip>:9455`).";
            };
          };
        }
      );
      default = { };
      description = "Declarative peer directory written to `/etc/kiln2/iroh-raft-peers.json` (defaults to canonical fleetDirectory Iroh Raft peers when empty).";
    };

    casDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "/var/lib/kiln2/cas";
      description = "Content-addressed BLAKE3 block directory passed to `--cas-dir` (shared with `kiln2-cas-quic.service`).";
    };

    autoElectTimeoutMs = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 0;
      description = "Automatic Raft failover watchdog timeout in milliseconds (`--auto-elect-timeout-ms`; `0` disables automatic failover).";
    };

    localWriteTokenFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional host-provisioned local loopback write-auth token file passed to `--local-write-token-file` (outside `/nix/store/`).";
    };

    generation = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1;
      description = "Monotonic positive Aspen generation pin passed to `kiln2 fleet-serve --generation`.";
    };

    maxRequests = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 0;
      description = "Maximum requests before exiting (`0` = unbounded production longrun).";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "molten";
      description = "System user running `molten-fabric.service` and `kiln2.service`.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "molten";
      description = "System group running `molten-fabric.service` and `kiln2.service`.";
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/kiln2";
      description = "Durable Redb state directory for `kiln2.service` (zero local SQLite).";
    };

    redbDbPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "/var/lib/kiln2/state.redb";
      description = "Durable Redb ACID database file path passed to `--redb-db-path` (zero SQLite).";
    };

    redbSnapshotPath = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/kiln2/redb-snapshot.json";
      description = "Verified `RedbRaftSnapshotEnvelope` path passed to `--redb-snapshot-path` (zero SQLite).";
    };

    githubWebhookSecretPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "/etc/kiln2/github-webhook.secret";
      description = "Host-provisioned HMAC-SHA256 GitHub webhook secret file path passed to `--github-webhook-secret-path` (omitted in shadow-readonly mode; never placed in `/nix/store/`).";
    };

    cockpitWebDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "/mantle/store/85191b418738537ecf9b21d025539110-kiln-cockpit-web";
      description = "Mantle-store static WASM Web Cockpit directory passed to `--cockpit-web-dir` and added to `ReadOnlyPaths`.";
    };

    leadershipTransferPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional verified `TransferLeadershipReceipt` JSON path passed to `--leadership-transfer-path`.";
    };

    localNodeId = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "64-hex Ed25519 Iroh endpoint ID for this host (auto-filled from hostPreset when null).";
    };

    fabricPeerHost = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.enum [
          "britton-desktop"
          "aspen1"
          "aspen2"
          "aspen3"
          "britton-mac-pro"
        ]
      );
      default = null;
      description = "Peer fleet host for mutual-auth `--fabric-peer` and `--peer-trust-root` (auto-filled from hostPreset when null).";
    };

    fabricPeerBindMode = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.enum [
          "direct-lan"
          "roaming"
        ]
      );
      default = null;
      description = "Optional underlay selector for the peer address in `--fabric-peer` (defaults to `bindMode`).";
    };

    fabricPeerAddressOverride = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional explicit IPv4 override for the `--fabric-peer` host address.";
    };

    fabricPeerUri = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional full `iroh://<64-hex>@<ip>:<port>` override for `--fabric-peer`.";
    };

    peerTrustRoot = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional explicit 64-hex (or comma-separated multi-peer 64-hex) `--peer-trust-root` override.";
    };

    aspenEndpoint = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional Aspen dataspace HTTPS endpoint passed to `--aspen-endpoint`.";
    };

    latticeEndpoint = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional Lattice control-plane HTTPS endpoint passed to `--lattice-endpoint`.";
    };

    mantleStoreBin = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Explicit static musl `/mantle/store/.../bin/mantle` binary for `kiln2-cas-quic.service` (required when `casQuic.enable = true`; zero Nix drift).";
    };

    moltenStoreBin = lib.mkOption {
      type = lib.types.str;
      default = "/mantle/store/cccfb3dbfc29a9175cd6542caeb77c3d-molten/bin/molten";
      description = "Explicit static musl `/mantle/store/.../bin/molten` binary (zero Nix `molten` drift).";
    };

    binaries = {
      kiln2 = lib.mkOption {
        type = lib.types.str;
        default = "/mantle/store/fe3460b1b236cfcf2ac8d7a608872e33-kiln2/bin/kiln2";
        description = "Static musl `/mantle/store/.../bin/kiln2` Wave 20.1 executable (zero NEEDED, zero `/nix/store`).";
      };

      molten = lib.mkOption {
        type = lib.types.str;
        default = cfg.moltenStoreBin;
        description = "Static musl `/mantle/store/.../bin/molten` executable (defaults to `moltenStoreBin`).";
      };

      aspenVault = lib.mkOption {
        type = lib.types.str;
        default = "/mantle/store/87e38a508ed204ab0f4860c02e30a561-aspen-vault/bin/aspen-vault";
        description = "Static musl `/mantle/store/.../bin/aspen-vault` executable.";
      };

      nushell = lib.mkOption {
        type = lib.types.str;
        default = "/mantle/store/2463190325fd12dbebdbfd0c38d26bdb-nushell/bin/nu";
        description = "Mantle-adopted `/mantle/store/.../bin/nu` executable used by `molten-fabric` lifecycle scripts.";
      };
    };

    casQuic = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Declaratively manage persistent `kiln2-cas-quic.service` (`mantle store delta serve --transport quic`).";
      };

      listen = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional non-wildcard IPv4:port listen address for `kiln2-cas-quic` (defaults to `<selectedLocalBindAddress>:<port>`).";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 9455;
        description = "UDP port for `kiln2-cas-quic.service` (`/onix/mantle-delta/1`).";
      };

      storeDir = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/kiln2/cas";
        description = "Content-addressed BLAKE3 CAS directory served by `kiln2-cas-quic.service`.";
      };

      secretKeyFile = lib.mkOption {
        type = lib.types.str;
        default = "/etc/kiln2/cas-quic.key";
        description = "Host-provisioned Ed25519 QUIC secret key path passed to `--secret-key-file` (outside `/nix/store/`).";
      };

      maxPayloadBytes = lib.mkOption {
        type = lib.types.ints.positive;
        default = 67108864;
        description = "Maximum QUIC FastCDC delta payload size in bytes (`--max-payload-bytes`).";
      };

      logLevel = lib.mkOption {
        type = lib.types.str;
        default = "info";
        description = "Log level passed to `mantle store delta serve --log-level`.";
      };

      peers = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              host = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Optional host name override (defaults to attribute name).";
              };
              addr = lib.mkOption {
                type = lib.types.str;
                description = "Peer CAS QUIC socket address (`<ip>:9455`).";
              };
              endpointId = lib.mkOption {
                type = lib.types.str;
                description = "Peer 64-hex Ed25519 QUIC endpoint ID.";
              };
              storeDir = lib.mkOption {
                type = lib.types.str;
                default = "/var/lib/kiln2/cas";
                description = "Peer CAS store directory.";
              };
            };
          }
        );
        default = { };
        description = "Declarative CAS QUIC peer map written to `/etc/kiln2/cas-quic-peers.json` (defaults to canonical fleetDirectory peers when empty).";
      };
    };

    moltenFabric = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Declaratively manage `molten-fabric.service` with Ed25519 `source-gate-trust.json` gating.";
      };

      stateDir = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/molten-fabric";
        description = "State root for `molten-fabric.service` containing Ed25519 `source-gate-trust.json`.";
      };

      sourceGateTrustFile = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/molten-fabric/source-gate-trust.json";
        description = "Ed25519 `source-gate-trust.json` gate required via `ConditionPathExists`.";
      };

      trustedSourceGatePubkeys = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = ''
          Trusted 64-hex Ed25519 public keys written to `/etc/molten/trusted-source-gate-pubkeys.json`.
          Defaults to the host preset's pinned signer pubkey when available.
        '';
      };

      fleetTcbCaPath = lib.mkOption {
        type = lib.types.str;
        default = "/mantle/store/611e7831d72e8be615d37b921f78b262-noble-fleet-tcb-npkg-v3-74855007";
        description = "Mantle store path for the Noble Fleet TCB CA bundle (`ONIXOS_FLEET_TCB_CA_PATH`).";
      };

      fleetTcbManifestBlake3 = lib.mkOption {
        type = lib.types.str;
        default = "611e7831d72e8be615d37b921f78b26283e150e416b40ed6dd673e5028e7fe69";
        description = "Pinned 64-hex BLAKE3 digest for `ONIX_FLEET_TCB_MANIFEST_BLAKE3`.";
      };

      irohBindAddress = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional IPv4 override for `molten-fabric` `--live-bind` (defaults to `bindMode` selection).";
      };

      irohPort = lib.mkOption {
        type = lib.types.port;
        default = 9444;
        description = "UDP port for `molten-fabric` Iroh QUIC transport.";
      };

      maxTicks = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3600;
        description = "Bounded ticks per `molten node serve` loop iteration.";
      };

      tickIntervalMs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 5000;
        description = "Tick interval in milliseconds.";
      };

      liveMaxEvents = lib.mkOption {
        type = lib.types.ints.positive;
        default = 4096;
        description = "Maximum live Iroh events per serve window.";
      };

      liveEventTimeoutMs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 10000;
        description = "Live Iroh event poll timeout in milliseconds.";
      };

      maxRequestsPerTick = lib.mkOption {
        type = lib.types.ints.positive;
        default = 64;
        description = "Bounded requests processed per tick.";
      };
    };

    aspenVault = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Declaratively manage `aspen-vault.service` with systemd credential loading and 5-node peer map.";
      };

      httpListen = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1:8443";
        description = "Loopback HTTP listen address for `aspen-vault serve --listen`.";
      };

      irohBindAddress = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional IPv4 override for `aspen-vault` `--iroh-listen` (defaults to `bindMode` selection).";
      };

      irohPort = lib.mkOption {
        type = lib.types.port;
        default = 8444;
        description = "UDP port for `aspen-vault` Iroh QUIC transport (`/onix/vault/1`).";
      };

      kekFile = lib.mkOption {
        type = lib.types.str;
        default = "/etc/aspen-vault/kek.key";
        description = "Host-provisioned KEK path loaded strictly via systemd `LoadCredential=kek:...`.";
      };

      irohKeyFile = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/kiln-fleet/iroh-secret.key";
        description = "Host-provisioned Iroh Ed25519 secret key loaded strictly via systemd `LoadCredential=iroh-key:...`.";
      };
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Open UDP ports for `molten-fabric` (`9444`) and `aspen-vault` (`8444`) on the active underlay interface.";
    };

    lanInterface = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional LAN interface name when `openFirewall = true` and `bindMode = \"direct-lan\"`.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = isMantleStorePath cfg.binaries.kiln2;
        message = "services.kiln2Cluster.binaries.kiln2 must reside under /mantle/store/ with zero /nix/store/ references.";
      }
      {
        assertion = !cfg.moltenFabric.enable || isMantleStorePath cfg.binaries.molten;
        message = "services.kiln2Cluster.binaries.molten must reside under /mantle/store/ with zero /nix/store/ references.";
      }
      {
        assertion = isMantleStorePath cfg.moltenStoreBin;
        message = "services.kiln2Cluster.moltenStoreBin must reside under /mantle/store/ with zero /nix/store/ references.";
      }
      {
        assertion = cfg.mantleStoreBin == null || isMantleStorePath cfg.mantleStoreBin;
        message = "services.kiln2Cluster.mantleStoreBin must reside under /mantle/store/ with zero /nix/store/ references.";
      }
      {
        assertion = !cfg.casQuic.enable || (cfg.mantleStoreBin != null && isMantleStorePath cfg.mantleStoreBin);
        message = "services.kiln2Cluster.casQuic.enable=true requires an explicit static musl services.kiln2Cluster.mantleStoreBin under /mantle/store/.";
      }
      {
        assertion = !cfg.moltenFabric.enable || isMantleStorePath cfg.binaries.nushell;
        message = "services.kiln2Cluster.binaries.nushell must reside under /mantle/store/ with zero /nix/store/ references.";
      }
      {
        assertion = !cfg.moltenFabric.enable || isMantleStorePath cfg.moltenFabric.fleetTcbCaPath;
        message = "services.kiln2Cluster.moltenFabric.fleetTcbCaPath must reside under /mantle/store/ with zero /nix/store/ references.";
      }
      {
        assertion = !cfg.aspenVault.enable || isMantleStorePath cfg.binaries.aspenVault;
        message = "services.kiln2Cluster.binaries.aspenVault must reside under /mantle/store/ with zero /nix/store/ references.";
      }
      {
        assertion =
          cfg.shadowReadonly -> (builtins.match "^shadow-[a-z0-9-]+$" cfg.clusterId != null);
        message = "services.kiln2Cluster: shadowReadonly=true requires clusterId matching \"^shadow-[a-z0-9-]+$\".";
      }
      {
        assertion = cfg.cockpitWebDir == null || isMantleStorePath cfg.cockpitWebDir;
        message = "services.kiln2Cluster.cockpitWebDir must reside under /mantle/store/ with zero /nix/store/ references.";
      }
      {
        assertion =
          cfg.githubWebhookSecretPath == null
          || (
            lib.hasPrefix "/" cfg.githubWebhookSecretPath
            && !(lib.hasInfix "/nix/store/" cfg.githubWebhookSecretPath)
          );
        message = "services.kiln2Cluster.githubWebhookSecretPath must be an absolute runtime path outside /nix/store/.";
      }
      {
        assertion =
          (!cfg.shadowReadonly)
          -> (
            cfg.clusterId == "onix-prod"
            && isHex64 selectedLocalNodeId
            && isPeerTrustRootCsv selectedPeerTrustRoot
            && (lib.hasPrefix "iroh://" selectedFabricPeerUri || cfg.irohPeers != [ ])
          );
        message = "services.kiln2Cluster: live cutover mode requires clusterId=\"onix-prod\", 64-hex localNodeId, 64-hex (or comma-separated multi-peer) peerTrustRoot, and mutual-auth iroh:// fabricPeerUri or irohPeers.";
      }
      {
        assertion =
          (cfg.irohBind != null || cfg.irohPeers != [ ]) -> (cfg.irohSecretKeyFile != null);
        message = "services.kiln2Cluster: irohBind and irohPeers require irohSecretKeyFile.";
      }
      {
        assertion =
          cfg.irohSecretKeyFile == null
          || (lib.hasPrefix "/" cfg.irohSecretKeyFile && !(lib.hasInfix "/nix/store/" cfg.irohSecretKeyFile));
        message = "services.kiln2Cluster.irohSecretKeyFile must be an absolute runtime path outside /nix/store/.";
      }
      {
        assertion =
          cfg.localWriteTokenFile == null
          || (lib.hasPrefix "/" cfg.localWriteTokenFile && !(lib.hasInfix "/nix/store/" cfg.localWriteTokenFile));
        message = "services.kiln2Cluster.localWriteTokenFile must be an absolute runtime path outside /nix/store/.";
      }
      {
        assertion = cfg.irohBind == null || !(lib.hasPrefix "0.0.0.0:" cfg.irohBind);
        message = "services.kiln2Cluster.irohBind forbids wildcard 0.0.0.0 binds.";
      }
      {
        assertion = builtins.all isIrohPeerSpec cfg.irohPeers;
        message = "services.kiln2Cluster.irohPeers entries must match \"<64-hex>@<addr>:<port>\".";
      }
      {
        assertion =
          !cfg.casQuic.enable
          || (
            !(lib.hasPrefix "0.0.0.0:" selectedCasQuicListen)
            && lib.hasPrefix "/" cfg.casQuic.secretKeyFile
            && !(lib.hasInfix "/nix/store/" cfg.casQuic.secretKeyFile)
          );
        message = "services.kiln2Cluster.casQuic forbids wildcard 0.0.0.0 listens and requires secretKeyFile outside /nix/store/.";
      }
      {
        assertion =
          cfg.redbSnapshotPath != ""
          && lib.hasSuffix ".json" cfg.redbSnapshotPath
          && !(isSqliteLikePath cfg.redbSnapshotPath)
          && !(isSqliteLikePath cfg.stateDir)
          && (
            cfg.redbDbPath == null
            || (lib.hasSuffix ".redb" cfg.redbDbPath && !(isSqliteLikePath cfg.redbDbPath))
          );
        message = "services.kiln2Cluster: zero local SQLite allowed; redbDbPath (.redb) and redbSnapshotPath (.json) must point to Redb state files.";
      }
      {
        assertion =
          cfg.replicationBind == null || !(lib.hasPrefix "0.0.0.0:" cfg.replicationBind);
        message = "services.kiln2Cluster.replicationBind forbids wildcard 0.0.0.0 binds.";
      }
      {
        assertion =
          selectedFabricIrohBindAddress != "0.0.0.0" && selectedVaultIrohBindAddress != "0.0.0.0";
        message = "services.kiln2Cluster: wildcard 0.0.0.0 Iroh binds are forbidden.";
      }
      {
        assertion =
          cfg.bindMode != "direct-lan"
          || (
            isDirectLanIpv4 selectedFabricIrohBindAddress
            && isDirectLanIpv4 selectedVaultIrohBindAddress
          );
        message = "services.kiln2Cluster: bindMode=\"direct-lan\" requires 192.168.1.0/24 IPv4 binds for molten-fabric and aspen-vault.";
      }
      {
        assertion =
          cfg.bindMode != "roaming"
          || (
            isTailscaleIpv4 selectedFabricIrohBindAddress
            || isDirectLanIpv4 selectedFabricIrohBindAddress
            || selectedFabricIrohBindAddress == "127.0.0.1"
          );
        message = "services.kiln2Cluster: bindMode=\"roaming\" requires a Tailscale 100.* (or explicit non-wildcard) bind address.";
      }
      {
        assertion =
          !cfg.moltenFabric.enable
          || (
            isHex64 cfg.moltenFabric.fleetTcbManifestBlake3
            && builtins.all isHex64 selectedTrustedSourceGatePubkeys
          );
        message = "services.kiln2Cluster.moltenFabric: fleetTcbManifestBlake3 and every trustedSourceGatePubkeys entry must be 64-char lowercase hex.";
      }
      {
        assertion = lib.hasPrefix "127.0.0.1:" cfg.httpBind;
        message = "services.kiln2Cluster.httpBind must bind strictly to loopback 127.0.0.1:<port>.";
      }
      {
        assertion = !cfg.aspenVault.enable || lib.hasPrefix "127.0.0.1:" cfg.aspenVault.httpListen;
        message = "services.kiln2Cluster.aspenVault.httpListen must bind strictly to loopback 127.0.0.1:<port>.";
      }
    ];

    users.groups.${cfg.group} = { };
    users.users.${cfg.user} = {
      isSystemUser = true;
      group = cfg.group;
      home = cfg.moltenFabric.stateDir;
    };

    environment.etc =
      lib.optionalAttrs cfg.aspenVault.enable {
        "aspen-vault/peer-map.json" = {
          source = peerMapJson;
          mode = "0444";
        };
      }
      // lib.optionalAttrs cfg.moltenFabric.enable {
        "molten/fabric-serve.nu" = {
          text = fabricServeNuText;
          mode = "0755";
        };
        "molten/trusted-source-gate-pubkeys.json" = {
          source = trustedSourceGatePubkeysJson;
          mode = "0644";
        };
      }
      // lib.optionalAttrs hasPureIrohConfig {
        "kiln2/iroh-raft-peers.json" = {
          source = irohRaftPeersJson;
          mode = "0444";
        };
      }
      // lib.optionalAttrs (cfg.casQuic.enable || cfg.casQuic.peers != { }) {
        "kiln2/cas-quic-peers.json" = {
          source = casQuicPeersJson;
          mode = "0444";
        };
      };

    systemd.tmpfiles.rules =
      [
        "d ${cfg.stateDir} 0750 ${cfg.user} ${cfg.group} -"
      ]
      ++ lib.optionals (cfg.casDir != null) [
        "d ${cfg.casDir} 0750 ${cfg.user} ${cfg.group} -"
      ]
      ++ lib.optionals (cfg.casQuic.enable && cfg.casQuic.storeDir != cfg.casDir) [
        "d ${cfg.casQuic.storeDir} 0750 ${cfg.user} ${cfg.group} -"
      ]
      ++ lib.optionals cfg.moltenFabric.enable [
        "d ${cfg.moltenFabric.stateDir} 0750 ${cfg.user} ${cfg.group} -"
        "d ${cfg.moltenFabric.stateDir}/evidence 0750 ${cfg.user} ${cfg.group} -"
      ];

    networking.firewall = lib.mkIf cfg.openFirewall (
      let
        udpPorts =
          lib.optionals cfg.moltenFabric.enable [ cfg.moltenFabric.irohPort ]
          ++ lib.optionals cfg.aspenVault.enable [ cfg.aspenVault.irohPort ]
          ++ lib.optionals (cfg.irohBind != null) [ cfg.irohRaftPort ]
          ++ lib.optionals cfg.casQuic.enable [ cfg.casQuic.port ];
      in
      if cfg.bindMode == "roaming" then
        {
          interfaces.tailscale0.allowedUDPPorts = udpPorts;
        }
      else if cfg.lanInterface != null then
        {
          interfaces.${cfg.lanInterface}.allowedUDPPorts = udpPorts;
        }
      else
        {
          allowedUDPPorts = udpPorts;
        }
    );

    systemd.services.molten-fabric = lib.mkIf cfg.moltenFabric.enable {
      description = "Molten Aspen fabric daemon on ${effectiveHostName} (zero-Nix Mantle v2 trust + Iroh QUIC, ${cfg.bindMode})";
      after = [ "network-online.target" ] ++ lib.optionals (cfg.bindMode == "roaming") [ "tailscaled.service" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      unitConfig = {
        ConditionPathExists = cfg.moltenFabric.sourceGateTrustFile;
        StartLimitIntervalSec = 60;
        StartLimitBurst = 3;
      };
      environment = {
        HOME = cfg.moltenFabric.stateDir;
        ONIXOS_FLEET_TCB_CA_PATH = cfg.moltenFabric.fleetTcbCaPath;
        ONIX_FLEET_TCB_MANIFEST_BLAKE3 = cfg.moltenFabric.fleetTcbManifestBlake3;
      };
      serviceConfig = strictServiceHardening // {
        Type = "simple";
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = cfg.moltenFabric.stateDir;
        ExecStartPre = lib.concatStringsSep " " [
          cfg.binaries.molten
          "node run"
          "--state-root ${cfg.moltenFabric.stateDir}"
          "--unclean-restart classify"
          "--startup-out ${cfg.moltenFabric.stateDir}/evidence/startup.preserves"
        ];
        ExecStart = "${cfg.binaries.nushell} --no-config-file /etc/molten/fabric-serve.nu";
        ExecStop = ''${cfg.binaries.nushell} --no-config-file -c "touch ${cfg.moltenFabric.stateDir}/stop"'';
        ExecStopPost = lib.concatStringsSep " " [
          "-${cfg.binaries.molten}"
          "node stop"
          "--state-root ${cfg.moltenFabric.stateDir}"
          "--shutdown-out ${cfg.moltenFabric.stateDir}/evidence/shutdown.preserves"
          "--receipt-out ${cfg.moltenFabric.stateDir}/evidence/shutdown-control.preserves"
        ];
        Restart = "on-failure";
        RestartSec = "5s";
        ReadOnlyPaths = [
          "/etc/molten/trusted-source-gate-pubkeys.json"
          "/etc/molten/fabric-serve.nu"
          cfg.moltenFabric.fleetTcbCaPath
          moltenStoreDir
          nushellStoreDir
        ];
        ReadWritePaths = [
          cfg.moltenFabric.stateDir
        ];
      };
    };

    systemd.services.aspen-vault = lib.mkIf cfg.aspenVault.enable {
      description = "Aspen Vault Authority on ${effectiveHostName} (${cfg.aspenVault.httpListen} + Iroh ${selectedVaultIrohBindAddress}:${toString cfg.aspenVault.irohPort})";
      after = [ "network-online.target" ] ++ lib.optionals (cfg.bindMode == "roaming") [ "tailscaled.service" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      unitConfig = {
        StartLimitIntervalSec = 60;
        StartLimitBurst = 3;
      };
      serviceConfig = strictServiceHardening // {
        Type = "simple";
        DynamicUser = true;
        StateDirectory = "aspen-vault";
        StateDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/aspen-vault";
        LoadCredential = [
          "kek:${cfg.aspenVault.kekFile}"
          "iroh-key:${cfg.aspenVault.irohKeyFile}"
        ];
        ExecStart = lib.concatStringsSep " " [
          cfg.binaries.aspenVault
          "serve"
          "--listen ${cfg.aspenVault.httpListen}"
          "--kek-file %d/kek"
          "--state-dir /var/lib/aspen-vault"
          "--iroh-key-file %d/iroh-key"
          "--peer-map /etc/aspen-vault/peer-map.json"
          "--iroh-listen ${selectedVaultIrohBindAddress}:${toString cfg.aspenVault.irohPort}"
        ];
        Restart = "on-failure";
        RestartSec = "2s";
        ReadOnlyPaths = [
          "/etc/aspen-vault/peer-map.json"
          aspenVaultStoreDir
        ];
      };
    };

    systemd.services.kiln2 = {
      description = "kiln2 Wave 20.1 Pure-Iroh Cluster Service on ${effectiveHostName} (role=${cfg.role}, Mantle static musl, zero Nix, zero SQLite, ${cfg.clusterId})";
      after =
        [ "network-online.target" ]
        ++ lib.optionals (cfg.bindMode == "roaming" || cfg.irohBind != null) [ "tailscaled.service" ]
        ++ lib.optionals cfg.moltenFabric.enable [ "molten-fabric.service" ]
        ++ lib.optionals cfg.aspenVault.enable [ "aspen-vault.service" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      unitConfig = {
        ConditionPathExists = cfg.redbSnapshotPath;
        StartLimitIntervalSec = 60;
        StartLimitBurst = 3;
      };
      serviceConfig = strictServiceHardening // {
        Type = "simple";
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = cfg.stateDir;
        ExecStart = lib.concatStringsSep " " kiln2ExecArgs;
        Restart = "on-failure";
        RestartSec = "2s";
        ReadOnlyPaths = kiln2ReadOnlyPaths;
        ReadWritePaths = kiln2ReadWritePaths;
      };
    };

    systemd.services.kiln2-cas-quic = lib.mkIf cfg.casQuic.enable {
      description = "kiln2 Wave 20.1 Persistent Ed25519 QUIC FastCDC Delta CAS Service on ${effectiveHostName} (${selectedCasQuicListen})";
      after =
        [ "network-online.target" ]
        ++ lib.optionals (cfg.bindMode == "roaming" || lib.hasPrefix "100." selectedCasQuicListen) [
          "tailscaled.service"
        ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      unitConfig = {
        ConditionPathExists = cfg.casQuic.secretKeyFile;
        StartLimitIntervalSec = 60;
        StartLimitBurst = 3;
      };
      environment = {
        HOME = cfg.stateDir;
      };
      serviceConfig = strictServiceHardening // {
        Type = "simple";
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = cfg.stateDir;
        ExecStart = lib.concatStringsSep " " [
          cfg.mantleStoreBin
          "store"
          "delta"
          "serve"
          "--log-level"
          cfg.casQuic.logLevel
          "--transport"
          "quic"
          "--listen"
          selectedCasQuicListen
          "--store-dir"
          cfg.casQuic.storeDir
          "--secret-key-file"
          cfg.casQuic.secretKeyFile
          "--max-payload-bytes"
          (toString cfg.casQuic.maxPayloadBytes)
          "--json"
        ];
        Restart = "on-failure";
        RestartSec = "2s";
        ReadOnlyPaths = lib.unique (
          [
            (builtins.dirOf cfg.casQuic.secretKeyFile)
            cfg.casQuic.storeDir
          ]
          ++ lib.optionals (mantleStoreDir != null) [ mantleStoreDir ]
        );
      };
    };
  };
}
