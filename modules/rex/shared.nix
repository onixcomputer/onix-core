{
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    inputs.rex.nixosModules.default
    ./onix-mesh.nix
  ];

  # r[impl onix.rex.restricted-server]
  # The host has only root SSH access. Terminals must not run as root.
  services.rex = {
    enable = true;
    socketMode = "0600";
  };
  services.onix-mesh.enable = lib.mkDefault true;
  users.users.rex.shell = pkgs.bashInteractive;
}
