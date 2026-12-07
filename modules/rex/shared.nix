{
  inputs,
  pkgs,
  ...
}:
{
  imports = [ inputs.rex.nixosModules.default ];

  # r[impl onix.rex.restricted-server]
  # The host has only root SSH access. Terminals must not run as root.
  services.rex = {
    enable = true;
    socketMode = "0600";
  };
  users.users.rex.shell = pkgs.bashInteractive;
}
