_: {
  networking.hostName = "spark-6d1b";
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/9f3cd4b6-f34e-435e-9fcf-ed7861f7cf99";
    fsType = "ext4";
    options = [ "rw" ];
  };

  environment.etc."spark/node.env".text = ''
    MENTAT_SECRET_FILE=/etc/spark/mentat.key
    MENTAT_NODE_IP=10.45.0.2
    MENTAT_ANNOUNCE_IFACES=enp1s0f0np0,enP2p1s0f1np1
  '';

  systemd.network.networks = {
    "10-lan" = {
      matchConfig.MACAddress = "4c:bb:47:ea:6d:1b";
      linkConfig.RequiredForOnline = false;
      address = [ "192.168.1.233/24" ];
      routes = [ { Gateway = "192.168.1.1"; } ];
      networkConfig.IPv6AcceptRA = true;
    };
    "20-fabric-a" = {
      matchConfig.MACAddress = "4c:bb:47:ea:6d:1c";
      address = [ "10.45.0.2/30" ];
      linkConfig.MTUBytes = 9000;
      networkConfig = {
        LinkLocalAddressing = "no";
        IPv6AcceptRA = false;
      };
    };
    "21-fabric-b" = {
      matchConfig.MACAddress = "4c:bb:47:ea:6d:21";
      address = [ "10.46.0.2/30" ];
      linkConfig.MTUBytes = 9000;
      networkConfig = {
        LinkLocalAddressing = "no";
        IPv6AcceptRA = false;
      };
    };
  };
}
