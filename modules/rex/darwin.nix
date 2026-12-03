{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
  username = config.system.primaryUser;
  inherit (config.users.users.${username}) home;
in
{
  # r[impl onix.rex.mac-server]
  environment.systemPackages = [ rex ];

  # A system launchd job as the primary user keeps the personal socket alive
  # even when nobody is logged in to the GUI.
  launchd.daemons.rex.serviceConfig = {
    UserName = username;
    ProgramArguments = [
      (lib.getExe rex)
      "server"
      "run"
    ];
    EnvironmentVariables = {
      HOME = home;
      PATH = "/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      REX_TERM = "xterm-256color";
    };
    WorkingDirectory = home;
    RunAtLoad = true;
    KeepAlive = true;
  };
}
