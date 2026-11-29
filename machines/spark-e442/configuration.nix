_: {
  networking.hostName = "spark-e442";
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/d27bfd26-ff30-400e-9eca-9cdf73de9406";
    fsType = "ext4";
    options = [ "rw" ];
  };

  environment.etc."spark/node.env".text = ''
    MENTAT_SECRET_FILE=/etc/spark/mentat.key
    MENTAT_NODE_IP=10.45.0.1
    MENTAT_ANNOUNCE_IFACES=enp1s0f0np0,enP2p1s0f1np1
  '';

  systemd.network.networks = {
    "10-lan" = {
      matchConfig.MACAddress = "4c:bb:47:2c:e4:42";
      address = [ "192.168.1.244/24" ];
      routes = [ { Gateway = "192.168.1.1"; } ];
      linkConfig.RequiredForOnline = false;
      networkConfig.IPv6AcceptRA = true;
    };
    "20-fabric-a" = {
      matchConfig.MACAddress = "4c:bb:47:2c:e4:43";
      address = [ "10.44.0.1/30" ];
      routes = [
        {
          Destination = "10.46.0.1/32";
          Gateway = "10.44.0.2";
        }
      ];
      linkConfig.MTUBytes = 9000;
      networkConfig = {
        LinkLocalAddressing = "no";
        IPv6AcceptRA = false;
      };
    };
    "21-fabric-b" = {
      matchConfig.MACAddress = "4c:bb:47:2c:e4:48";
      address = [ "10.45.0.1/30" ];
      linkConfig.MTUBytes = 9000;
      networkConfig = {
        LinkLocalAddressing = "no";
        IPv6AcceptRA = false;
      };
    };
  };
}
