# Names shared by the Kiln fleet coordinator, its agent hosts and the agents'
# MCP registration (docs/kiln-fleet.md). Kiln owns claims and work order; herdr
# runs the agents it dispatches, in one headless session per agent host.
{ lib, self }:
let
  swarm = import ../swarm-news/lib.nix { inherit lib self; };
  publicVar =
    machine: generator: file:
    let
      path = "${self}/vars/per-machine/${machine}/${generator}/${file}/value";
    in
    if builtins.pathExists path then lib.fileContents path else null;
in
rec {
  # Kiln runs as its own account so the agents it dispatches cannot write
  # its ledger or verifier repositories.
  serviceUser = "kiln-fleet";
  # Kiln's fleet service runs beside kiln-web-service on the swarm site host.
  coordinator = swarm.siteMachine;
  coordinatorAddress = swarm.siteTailnetAddress;
  port = 8095;
  loopbackServerUrl = "http://127.0.0.1:${toString port}";
  serverUrl = "http://${coordinatorAddress}:${toString port}";
  consoleUrl = "https://${coordinator}.bison-tailor.ts.net:9443";
  inherit (swarm) user;
  enrolledActors = [
    "operator"
    user
  ];

  # Machines whose herdr `kiln` session runs dispatched agents or participates
  # in Kiln fleet observation, pressure probes, and status reporting.
  # All 5 live fleet nodes are enrolled; britton-mac-pro (aarch64-linux) runs
  # with 0 omp dispatch slots as a native builder + MLX inference worker.
  agentHosts = [
    "britton-desktop"
    "aspen1"
    "aspen2"
    "aspen3"
    "britton-mac-pro"
  ];
  herdrSession = "kiln";

  # Saved hc (herdr-core) peer machine names on the coordinator (`hc machine add
  # <target> --name <name>`), the ssh targets Kiln fetches agent commits from,
  # and the account home on each host.
  herdrMachines = {
    aspen3 = "aspen3";
    aspen1 = "aspen1";
    aspen2 = "aspen2";
    britton-mac-pro = "britton-mac-pro";
  };
  sshTargets = {
    britton-desktop = "${user}@localhost";
    aspen3 = "${user}@aspen3-1";
    aspen1 = "${user}@aspen1.local";
    aspen2 = "${user}@100.82.25.30";
    britton-mac-pro = "root@100.106.23.67";
  };
  homes = lib.genAttrs agentHosts (
    host: if host == "britton-mac-pro" then "/var/lib/kiln-mantle" else "/home/${user}"
  );
  worktreeRoot = machine: "${homes.${machine}}/.local/state/kiln-fleet/worktrees";

  # Kiln's ssh public key (clan vars `kiln-fleet-ssh` on the coordinator);
  # null until generated.
  sshPublicKey = publicVar coordinator "kiln-fleet-ssh" "id_ed25519.pub";

  # Agent kinds and slots each host offers to dispatched work.
  agents = {
    britton-desktop = [
      {
        kind = "omp";
        slots = 2;
        args = [ ];
      }
    ];
    aspen3 = [
      {
        kind = "omp";
        slots = 2;
        args = [ ];
      }
    ];
    aspen1 = [
      {
        kind = "omp";
        slots = 2;
        args = [ ];
      }
    ];
    aspen2 = [
      {
        kind = "omp";
        slots = 2;
        args = [ ];
      }
    ];
    britton-mac-pro = [ ];
  };

  # Repositories enrolled for dispatched work, with each host's checkout.
  # A host without a checkout is never chosen for that repository.
  # OnixResearch/kiln is also in `observedRepositories`: that entry keeps
  # feeding Cairn intake and GitHub polling, while this one adds dispatch
  # placement and capture authority. Enrollment de-duplicates the name.
  repositories = {
    "brittonr/kiln-fleet-sandbox".checkouts = lib.genAttrs [ "britton-desktop" "aspen3" ] (
      host: "${homes.${host}}/git/kiln-fleet-sandbox"
    );
    "OnixResearch/kiln".checkouts = lib.genAttrs [ "britton-desktop" "aspen3" "aspen1" "aspen2" ] (
      host: "${homes.${host}}/git/OnixResearch/kiln"
    );
    "OnixResearch/cairn".checkouts = lib.genAttrs [ "britton-desktop" "aspen3" ] (
      host: "${homes.${host}}/git/OnixResearch/cairn"
    );
    "OnixResearch/lattice".checkouts = lib.genAttrs [ "britton-desktop" "aspen3" ] (
      host: "${homes.${host}}/git/OnixResearch/lattice"
    );
    "OnixResearch/mantle".checkouts = lib.genAttrs [ "britton-desktop" "aspen3" "aspen2" ] (
      host: "${homes.${host}}/git/OnixResearch/mantle"
    );
    "OnixResearch/mneme".checkouts = lib.genAttrs [ "britton-desktop" "aspen3" ] (
      host: "${homes.${host}}/git/OnixResearch/mneme"
    );
  };

  # Repositories enrolled for read-only Cairn snapshot intake and GitHub issue
  # polling into the Fleet implementation ledger without granting automatic
  # agent dispatch placement (they have no checkouts in inventory.json until
  # explicitly promoted to `repositories`).
  observedRepositories = {
    "OnixResearch/kiln" = {
      project = "kiln";
      checkout = "${homes.${coordinator}}/git/OnixResearch/kiln";
      cairnPolicy = "cairn-policy/generated/cairn-policy.json";
      githubId = 1421187104;
    };
    "OnixResearch/mantle" = {
      project = "mantle";
      checkout = "${homes.${coordinator}}/git/OnixResearch/mantle";
      githubId = 1201634195;
    };
    "OnixResearch/mneme" = {
      project = "mneme";
      checkout = "${homes.${coordinator}}/git/OnixResearch/mneme";
      githubId = 1453167197;
    };
    "OnixResearch/lattice" = {
      project = "lattice";
      checkout = "${homes.${coordinator}}/git/OnixResearch/lattice";
      githubId = 1310001165;
    };
    "OnixResearch/valence" = {
      project = "valence";
      checkout = "${homes.${coordinator}}/git/OnixResearch/valence";
      githubId = 1292615383;
    };
    "OnixResearch/cairn" = {
      project = "cairn";
      checkout = "${homes.${coordinator}}/git/OnixResearch/cairn";
      cairnPolicy = "cairn-policy/generated/cairn-policy.json";
      githubId = 1242548311;
    };
    "OnixResearch/noble-lang" = {
      project = "noble-lang";
      checkout = "${homes.${coordinator}}/git/OnixResearch/noble-lang";
      githubId = 1375233933;
    };
    "OnixResearch/octet" = {
      project = "octet";
      checkout = "${homes.${coordinator}}/git/OnixResearch/octet";
      githubId = 1189448989;
    };
    "OnixResearch/bounded-exec" = {
      project = "bounded-exec";
      checkout = "${homes.${coordinator}}/git/OnixResearch/bounded-exec";
      githubId = 1310004939;
    };
    "OnixResearch/onix-artifact" = {
      project = "onix-artifact";
      checkout = "${homes.${coordinator}}/git/OnixResearch/artifact";
      githubId = 1305844778;
    };
    "onixcomputer/onix-core" = {
      project = "onix-core";
      checkout = "${homes.${coordinator}}/git/onix-core";
      githubId = 1022760605;
    };
    "onixcomputer/onix-modules" = {
      project = "onixos";
      checkout = "${homes.${coordinator}}/git/OnixResearch/onixos";
      githubId = 1198850128;
    };
    "brittonr/aspen" = {
      project = "aspen";
      checkout = "${homes.${coordinator}}/git/OnixResearch/aspen";
      githubId = 816931615;
    };
  };

  # Tailscale node names the fleet API accepts, mapped to machine labels.
  peers = {
    "britton-desktop.bison-tailor.ts.net." = "britton-desktop";
    "aspen3-1.bison-tailor.ts.net." = "aspen3";
    "aspen1.bison-tailor.ts.net." = "aspen1";
    "aspen2-1.bison-tailor.ts.net." = "aspen2";
    "britton-mac-pro.bison-tailor.ts.net." = "britton-mac-pro";
  };

  # Cryptographic Ed25519 Iroh EndpointIds per fleet machine (persisted at
  # /var/lib/kiln-fleet/iroh-secret.key on each host; britton-mac-pro shares
  # its Mantle/Iroh Ed25519 host identity).
  irohEndpointIds = {
    britton-desktop = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5";
    aspen1 = "1188c84b9d6e88f43d06d1a929e4a6f358b18da855ac9cfbbbea0572b3b76a94";
    aspen3 = "3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b";
    aspen2 = "7599556b6d604900f95517cc868add59230f6abbf2751ade715664cebb5212fa";
    britton-mac-pro = "3045fa126eced690307e2d86013c8af9315784fb3e7e6d1d0ff9c4cae898ad47";
  };

  # Cryptographic Ed25519 Iroh EndpointIds the fleet API accepts over
  # /onix/kiln-rpc/1 and /onix/kiln-raft/1, mapped to machine labels.
  irohPeers = {
    "${irohEndpointIds.britton-desktop}" = "britton-desktop";
    "${irohEndpointIds.aspen1}" = "aspen1";
    "${irohEndpointIds.aspen3}" = "aspen3";
    "${irohEndpointIds.aspen2}" = "aspen2";
    "${irohEndpointIds.britton-mac-pro}" = "britton-mac-pro";
  };

  # Direct RFC1918 LAN addresses & physical interfaces for zero-Tailscale
  # Iroh QUIC RPC (:9421) and Molten Raft (:9420) underlay.
  lanAddresses = {
    britton-desktop = "192.168.1.252";
    aspen1 = "192.168.1.239";
    aspen3 = "192.168.1.132";
    aspen2 = "192.168.1.130";
    britton-mac-pro = "192.168.1.52";
  };

  lanInterfaces = {
    britton-desktop = "enp13s0";
    aspen1 = "enp191s0";
    aspen3 = "eth0";
    aspen2 = "enp191s0";
    britton-mac-pro = "end0";
  };

  coordinatorLanAddress = lanAddresses.${coordinator};
  coordinatorIrohUrl = "iroh://${irohEndpointIds.${coordinator}}@${coordinatorLanAddress}:${toString irohRpcPort}";

  allEnrolledRepositories = lib.unique (
    lib.attrNames repositories ++ lib.attrNames observedRepositories
  );

  # 3-node static Molten Raft HA voter topology over direct LAN (QUIC :9420
  # Raft, Iroh QUIC :9421 RPC, loopback-only local HTTP API on :8095 / :8096 on
  # aspen1 & aspen2 to avoid music-assistant:8095). Zero Tailscale dependency.
  # Quorum stays strictly on always-on hosts (britton-desktop, aspen1, aspen2);
  # portable laptop aspen3 and aarch64 worker britton-mac-pro stay non-voting
  # learners/agent hosts so unplugging aspen3 never threatens Raft quorum.
  raftPort = 9420;
  irohRpcPort = 9421;
  clusterKeyGenerator = "kiln-fleet-cluster-key";
  # 32 random bytes rendered as 64 ASCII hex bytes (>= MIN_CLUSTER_SECRET_BYTES = 32, <= 4096).
  clusterKeyRawBytes = 32;
  clusterKeyGenerated = builtins.pathExists "${self}/vars/shared/${clusterKeyGenerator}/cluster.key/secret";

  clusterNodes = {
    britton-desktop = {
      tailnetAddress = coordinatorAddress; # 100.110.43.11
      lanAddress = lanAddresses.britton-desktop; # 192.168.1.252
      lanIface = lanInterfaces.britton-desktop; # enp13s0
      raftPort = raftPort;
      apiPort = port; # 8095
    };
    aspen1 = {
      tailnetAddress = "100.100.103.95";
      lanAddress = lanAddresses.aspen1; # 192.168.1.239
      lanIface = lanInterfaces.aspen1; # enp191s0
      raftPort = raftPort;
      apiPort = 8096;
    };
    aspen2 = {
      tailnetAddress = "100.82.25.30";
      lanAddress = lanAddresses.aspen2; # 192.168.1.130
      lanIface = lanInterfaces.aspen2; # enp191s0
      raftPort = raftPort;
      # Avoid music-assistant on :8095 (same as aspen1).
      apiPort = 8096;
    };
  };

  clusterPeersFor =
    host:
    lib.mapAttrs (_: node: "${node.lanAddress}:${toString node.raftPort}") (
      lib.filterAttrs (name: _: name != host) clusterNodes
    );

  clusterPeerApiUrlsFor =
    host:
    lib.mapAttrs (
      name: node: "iroh://${irohEndpointIds.${name}}@${node.lanAddress}:${toString irohRpcPort}"
    ) (lib.filterAttrs (name: _: name != host) clusterNodes);

  # Fixed LAN hosts stay strictly pinned to direct RFC1918 IPv4 + Ed25519
  # EndpointIds (sub-2ms underlay, zero public DHT, zero WAN relay dependency).
  fixedLanHosts = [
    "britton-desktop"
    "aspen1"
    "aspen3"
    "aspen2"
  ];

  # Roaming laptops travel off-LAN and use local mDNS + the self-hosted Onix
  # iroh-relay (zero Tailscale, zero third-party `n0.computer` relays, zero
  # public Mainline BitTorrent DHT).
  roamingHosts = [
    "britton-fw"
    "bonsai"
    "britton-mac-pro"
  ];

  selfHostedRelayUrl = "https://relay.onix.computer";

  # Canonical fixed-LAN peer records for `/etc/kiln/iroh-discovery.json`.
  fixedLanPeers = map (host: {
    inherit host;
    lan_address = lanAddresses.${host};
    iroh_rpc_port = irohRpcPort;
    endpoint_id = irohEndpointIds.${host};
    iroh_url = "iroh://${irohEndpointIds.${host}}@${lanAddresses.${host}}:${toString irohRpcPort}";
    raft_voter = builtins.hasAttr host clusterNodes;
  }) fixedLanHosts;

  # Roaming vs fixed-LAN Iroh discovery topology metadata consumed by
  # `modules/kiln-fleet/iroh-discovery.nix` and fleet clients.
  roamingDiscovery = {
    schema = "kiln.iroh-discovery.v1";
    defaultRelayUrl = selfHostedRelayUrl;
    inherit fixedLanHosts roamingHosts fixedLanPeers;
    fixedLanVoters = lib.attrNames clusterNodes;
    isFixedLanHost = host: builtins.elem host fixedLanHosts;
    isFixedLanVoter = host: builtins.hasAttr host clusterNodes;
    isRoamingHost = host: builtins.elem host roamingHosts;
    defaultModeFor =
      host:
      if builtins.elem host roamingHosts then
        "roaming_mdns_plus_self_relay"
      else
        "lan_direct_only";
    configFor =
      {
        host,
        mode ? roamingDiscovery.defaultModeFor host,
        selfHostedRelayUrl ? roamingDiscovery.defaultRelayUrl,
        mdnsEnabled ? (mode == "roaming_mdns_plus_self_relay"),
        publicDhtEnabled ? false,
        extraRelayUrls ? [ ],
      }:
      let
        relayUrls =
          if mode == "roaming_mdns_plus_self_relay" then
            lib.unique ([ selfHostedRelayUrl ] ++ extraRelayUrls)
          else
            extraRelayUrls;
      in
      {
        schema = "kiln.iroh-discovery.v1";
        inherit host mode;
        mdns_enabled = mdnsEnabled;
        public_dht_enabled = publicDhtEnabled;
        relay_urls = relayUrls;
        fixed_lan_peers = fixedLanPeers;
      };
  };
}
