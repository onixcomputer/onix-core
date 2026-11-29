{ config, lib, ... }:
let
  sshInterceptionDisabled =
    flag: flag != "--ssh" && !(lib.hasPrefix "--ssh=" flag && flag != "--ssh=false");
in
{
  config = lib.mkIf config.services.tailscale.enable {
    # r[impl onix.backup.openssh_transport]
    assertions = [
      {
        assertion = builtins.all sshInterceptionDisabled (
          config.services.tailscale.extraUpFlags ++ config.services.tailscale.extraSetFlags
        );
        message = "Borg receivers require OpenSSH forced-key commands; Tailscale SSH must stay disabled";
      }
    ];

    # extraUpFlags only run at login; converge already-authenticated receivers too.
    services.tailscale.extraSetFlags = [ "--ssh=false" ];
  };
}
