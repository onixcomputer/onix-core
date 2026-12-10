# Every swarm member's agents reach Kiln's fleet API: the `kiln-fleet` CLI
# with KILN_FLEET_SERVER set, and the `kiln` stdio MCP server registered with
# OMP, Claude Code, Codex and Antigravity through the swarm client.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  fleet = import ./lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  kilnPackages = inputs.kiln-fleet.packages.${pkgs.stdenv.hostPlatform.system};
  kilnFleet = kilnPackages.kiln-fleet;
  hostName = config.networking.hostName or "";
  clusterNode = fleet.clusterNodes.${hostName} or null;
  # Each Raft voter exposes a loopback-only API that forwards writes to the
  # current Raft leader over Ed25519 Iroh QUIC (:9421); non-voter hosts dial
  # the coordinator directly over Iroh QUIC.
  clientServerUrl =
    if clusterNode != null then
      "http://127.0.0.1:${toString clusterNode.apiPort}"
    else
      fleet.coordinatorIrohUrl;
in
{
  imports = [
    ./iroh-discovery.nix
  ];

  onix.kilnFleet.irohDiscovery.enable = lib.mkDefault true;

  environment.systemPackages = [ kilnFleet ] ++ lib.optionals pkgs.stdenv.isLinux [ kilnPackages.kiln-branchfs-fuse ];
  environment.variables.KILN_FLEET_SERVER = clientServerUrl;

  # A stable path, so the agents' own files survive generations.
  onix.swarmNews.agentMcpServers.kiln = {
    command = "/run/current-system/sw/bin/kiln-fleet";
    args = [
      "mcp"
      "--server"
      clientServerUrl
    ];
  };
}
