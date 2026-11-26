_: {
  networking.hostName = "spark-a0a0";
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/02a57489-a431-46d3-ab1c-3fb3dd966782";
    fsType = "ext4";
    options = [ "rw" ];
  };

  environment.etc."spark/node.env".text = ''
    MENTAT_SECRET_FILE=/etc/spark/mentat.key
    MENTAT_NODE_IP=10.46.0.1
    MENTAT_ANNOUNCE_IFACES=enp1s0f0np0,enP2p1s0f1np1
  '';

  systemd.network.networks = {
    "10-lan" = {
      matchConfig.MACAddress = "4c:bb:47:e8:a0:a0";
      linkConfig.RequiredForOnline = false;
      address = [ "192.168.1.234/24" ];
      routes = [ { Gateway = "192.168.1.1"; } ];
      networkConfig.IPv6AcceptRA = true;
    };
    "20-fabric-a" = {
      matchConfig.MACAddress = "4c:bb:47:e8:a0:a1";
      address = [ "10.46.0.1/30" ];
      routes = [
        {
          Destination = "10.45.0.2/32";
          Gateway = "10.46.0.2";
        }
      ];
      linkConfig.MTUBytes = 9000;
      networkConfig = {
        LinkLocalAddressing = "no";
        IPv6AcceptRA = false;
      };
    };
    "21-fabric-b" = {
      matchConfig.MACAddress = "4c:bb:47:e8:a0:a6";
      address = [ "10.44.0.2/30" ];
      routes = [
        {
          Destination = "10.45.0.1/32";
          Gateway = "10.44.0.1";
        }
      ];
      linkConfig.MTUBytes = 9000;
      networkConfig = {
        LinkLocalAddressing = "no";
        IPv6AcceptRA = false;
      };
    };
  };
}
