{
  inputs,
  self,
  machineDefinitions,
  ...
}:
let
  inherit (inputs.nixpkgs) lib;

  # Import modules
  core = import ./core { inherit inputs self machineDefinitions; };
  services = import ./services { inherit inputs self; };
  tags = import ./tags { inherit inputs; };

  inventory = {
    inherit (core) machines;
    # The dual-boot Mac retains its preexisting SSH host key and root-only
    # operator access. Do not enroll it in automatic NixOS service roles.
    tags.nixos = builtins.attrNames (
      lib.filterAttrs (
        name: machine: name != "britton-mac-pro" && (machine.machineClass or "nixos") == "nixos"
      ) machineDefinitions
    );
    instances = lib.recursiveUpdate (lib.recursiveUpdate core.instances services.instances) tags.instances;
  };
in
inventory
