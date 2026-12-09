{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  libconfigFormat = pkgs.formats.libconfig { };

  shairportConf = libconfigFormat.generate "shairport-sync-${config.networking.hostName}.conf" {
    general = {
      name = config.networking.hostName;
      output_backend = "pipewire";
    };
  };

  doubletakePkg = self.packages.${pkgs.stdenv.hostPlatform.system}.doubletake;

  airplayRx = pkgs.writeShellApplication {
    name = "airplay-rx";
    runtimeInputs = [
      pkgs.hostname
      pkgs.uxplay
    ];
    text = ''
      exec uxplay -n "$(hostname) Screen" -p 7000 -ca -nh "$@"
    '';
  };

  airplayRxDesktopItem = pkgs.makeDesktopItem {
    name = "airplay-rx";
    desktopName = "AirPlay Receiver (UxPlay)";
    comment = "Receive AirPlay screen mirroring and video via UxPlay";
    exec = "${airplayRx}/bin/airplay-rx";
    icon = "video-display";
    terminal = false;
    categories = [
      "AudioVideo"
      "Video"
      "Network"
    ];
  };
in
{
  # Avahi mDNS discovery and user-service publishing for AirPlay / RAOP
  services.avahi = {
    enable = lib.mkDefault true;
    nssmdns4 = lib.mkDefault true;
    publish = {
      enable = true;
      userServices = true;
      addresses = true;
    };
  };

  # PipeWire RAOP AirPlay audio sender — exposes AirPlay speakers / HomePods /
  # Shairport Sync receivers automatically as native PipeWire sinks.
  services.pipewire.extraConfig.pipewire."10-airplay-raop" = {
    "context.modules" = [
      {
        name = "libpipewire-module-raop-discover";
        args = { };
      }
    ];
  };

  # Network Precision Time Protocol daemon required for AirPlay 2 timing
  systemd.services.nqptp = {
    description = "Network Precision Time Protocol daemon for AirPlay 2";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.nqptp}/bin/nqptp";
      DynamicUser = true;
      AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
      CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
      Restart = "on-failure";
    };
  };

  # Shairport Sync AirPlay 2 audio receiver routed into the user's PipeWire session
  systemd.user.services.shairport-sync = {
    description = "Shairport Sync AirPlay 2 audio receiver";
    after = [
      "pipewire.service"
      "wireplumber.service"
      "network-online.target"
    ];
    wants = [ "pipewire.service" ];
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.shairport-sync-airplay2}/bin/shairport-sync -c ${shairportConf}";
      Restart = "on-failure";
      RestartSec = 3;
    };
  };

  environment.systemPackages = [
    pkgs.uxplay
    airplayRx
    airplayRxDesktopItem
    doubletakePkg
    pkgs.python3Packages.pyatv
  ];

  # AirPlay 2 (Shairport Sync + nqptp), mDNS, and UxPlay mirroring ports on LAN
  networking.firewall = {
    allowedTCPPorts = [
      5000 # Shairport Sync AirPlay 2
      7000 # UxPlay RTSP / AirPlay (pinned -p 7000)
      7001 # UxPlay mirroring data
      7002 # UxPlay audio / secondary
      7100 # UxPlay video mirroring
    ];
    allowedUDPPorts = [
      319 # nqptp PTP event
      320 # nqptp PTP general
      5353 # Avahi mDNS
    ];
    allowedUDPPortRanges = [
      {
        from = 6001;
        to = 6011;
      } # Shairport Sync timing / control / audio
      {
        from = 7000;
        to = 7002;
      } # UxPlay timing / audio / mirroring
    ];
  };
}
