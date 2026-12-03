{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
in
{
  # r[impl onix.rex.personal-server]
  environment.systemPackages = [ rex ];
  users.users.brittonr.linger = true;

  systemd.user.services.rex = {
    description = "Rex personal terminal server";
    path = [ "/run/current-system/sw" ];
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = "brittonr";
    environment = {
      # Keep SSH to machines without xterm-rex working without changing ssh_config.
      REX_TERM = "xterm-256color";
      GODEBUG = "";
      REX_CGROUP_DELEGATED = "1";
    };
    serviceConfig = {
      Type = "notify";
      ExecStart = "${lib.getExe rex} server run";
      Restart = "on-failure";
      RestartSec = "5s";
      KillMode = "mixed";
      OOMPolicy = "continue";
      Delegate = true;
      DelegateSubgroup = "server";
    };
  };
}
