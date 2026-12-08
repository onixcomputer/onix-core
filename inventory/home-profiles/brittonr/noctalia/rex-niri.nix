# Terminal-agnostic Rex-to-Niri bridge:
#   rex-niri / rex-attach  local + remote Rex session attachments in Niri tiles
#   rex-fleet-tunnels      persistent SSH tunnels into $XDG_RUNTIME_DIR/rex-fleet
#   rex-niri-daemon        desktop prompts (rex.ui.*), URL open, and OSC 7501 alerts
{
  config,
  lib,
  osConfig ? null,
  pkgs,
  ...
}:
let
  rexNiri = pkgs.callPackage ../../../../pkgs/rex-niri { };

  servicePath = "PATH=/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin";
  # Keep instantfill-vm and unknown hosts confirmation-gated for remote open.
  trustedRemoteOpenHosts = "britton-desktop,aspen1,aspen2,britton-air,cproof-brittonr";
  portMeshPort = "18080";
  isAspen3 = osConfig != null && (osConfig.networking.hostName or "") == "aspen3";
  portMeshBaseUrl = "https://aspen3-1.bison-tailor.ts.net:7444";
in
{
  options.onix.rexNiri.packages = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    internal = true;
    readOnly = true;
    default = {
      rex-niri = rexNiri;
    };
    description = "Rex-to-Niri bridge package, shared with Noctalia plugin and cockpit wiring.";
  };

  config = {
    home.packages = [ rexNiri ];

    home.sessionVariables = {
      REX_NIRI_TERMINAL = config.apps.terminal.command;
      REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
      REX_NIRI_PORT_MESH_PORT = portMeshPort;
      REX_NIRI_IROH_GROUP = "bots.liquid";
    }
    // lib.optionalAttrs isAspen3 {
      REX_NIRI_PORT_MESH_BASE_URL = portMeshBaseUrl;
    };

    systemd.user.services.rex-fleet-tunnels = {
      Unit = {
        Description = "Rex fleet persistent SSH tunnel supervisor";
        After = [
          "network-online.target"
          "rex.service"
        ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${lib.getExe' rexNiri "rex-niri"} tunnels";
        Environment = [ servicePath ];
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install = {
        WantedBy = [ "default.target" ];
      };
    };

    systemd.user.services.rex-niri-daemon = {
      Unit = {
        Description = "Rex-to-Niri desktop bridge daemon";
        After = [
          "graphical-session.target"
          "rex.service"
          "rex-fleet-tunnels.service"
        ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${lib.getExe' rexNiri "rex-niri"} daemon";
        Environment = [
          servicePath
          "REX_NIRI_TERMINAL=${config.apps.terminal.command}"
          "REX_NIRI_ALLOW_REMOTE_OPEN=${trustedRemoteOpenHosts}"
          "REX_NIRI_PORT_MESH_PORT=${portMeshPort}"
          "REX_NIRI_IROH_GROUP=bots.liquid"
        ]
        ++ lib.optional isAspen3 "REX_NIRI_PORT_MESH_BASE_URL=${portMeshBaseUrl}";
        Restart = "on-failure";
        RestartSec = 3;
      };
      Install = {
        WantedBy = [ "graphical-session.target" ];
      };
    };
  };
}
