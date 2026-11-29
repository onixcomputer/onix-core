# Aspen direct-stream qualification over the home LAN.
#
# Aspen's two-host direct-stream run (britton-desktop <-> aspen3) and the
# Kiln/Cloud Hypervisor migration run (aspen1 <-> aspen3) bind an explicit
# unicast LAN address on one fixed UDP port. This tag admits that port from the
# LAN subnet on each host's LAN interfaces only.
#
# Sources are the LAN subnet rather than exact peer addresses because every
# host here takes its LAN address from DHCP (aspen3's USB NIC especially), and
# an exact-address rule would silently drop the run after a lease moves. The
# interface list keeps the grant off tailscale0, docker bridges, the USB4 link
# and any other interface; IPv6 is not admitted.
#
# Peers record which runs need the grant. They must be symmetric: a host is a
# peer of each of its peers.
{
  config,
  lib,
  ...
}:
let
  policy = builtins.fromJSON (builtins.readFile ./aspen-direct-stream.json);
  inherit (policy)
    port
    lanSubnet
    lanInterfaces
    peers
    ;

  hostname = config.networking.hostName;
  interfaces = lanInterfaces.${hostname} or [ ];
  hostPeers = peers.${hostname} or [ ];
  asymmetricPeers = lib.filter (peer: !(lib.elem hostname (peers.${peer} or [ ]))) hostPeers;

  nftInterfaceSet = "{ ${lib.concatMapStringsSep ", " (iface: ''"${iface}"'') interfaces} }";
in
{
  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = interfaces != [ ] && hostPeers != [ ];
          message = ''
            The aspen-direct-stream tag requires LAN interfaces and peers for ${hostname}.
            Add ${hostname} to lanInterfaces and peers in inventory/tags/aspen-direct-stream.json
            before assigning the tag.
          '';
        }
        {
          assertion = asymmetricPeers == [ ];
          message = ''
            aspen-direct-stream peers must be symmetric: ${lib.concatStringsSep ", " asymmetricPeers}
            does not list ${hostname} in inventory/tags/aspen-direct-stream.json.
          '';
        }
      ];
    }

    (lib.mkIf (interfaces != [ ]) {
      networking.firewall.extraInputRules = ''
        iifname ${nftInterfaceSet} ip saddr ${lanSubnet} udp dport ${toString port} counter accept comment "aspen direct stream: LAN peers ${lib.concatStringsSep " " hostPeers}"
      '';
    })
  ];
}
