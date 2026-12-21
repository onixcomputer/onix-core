# Native host Molten node daemon (`molten-node.service`, aliased to Aspen's
# `molten.service` unit) replacing legacy per-host Cloud Hypervisor Molten VMs
# (`cloud-hypervisor-molten-vm-*`) across always-on voters britton-desktop,
# aspen1, and aspen2 (with aspen3 as a non-voting host).
#
# Runs alongside the 3-node Aspen `molten-raft-runtime` quorum embedded in
# `kiln-fleet.service` over Iroh QUIC.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cohort = import ../molten-cohort/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  system = pkgs.stdenv.hostPlatform.system;
  binding = inputs.molten.packages.${system}.molten-startup-source-binding;
  sourceTrust = import ../molten-cohort/source-trust.nix {
    inherit pkgs lib binding;
    verifier = inputs.molten.inputs.nixpkgs.legacyPackages.${system}.nix;
    publicKey = cohort.sourceSignerPublicKey;
  };
in
{
  # NOTE: `inputs.molten.nixosModules.molten` is imported at the top-level
  # `machines/<host>/configuration.nix` so OnixOS machines (like `aspen2`)
  # avoid infinite recursion resolving `inputs` inside nested `imports`.
  config = {
    services.molten = {
      enable = true;
      package = binding;
      nodeId = "node:${config.networking.hostName}";
      sourceTrustFile = "${sourceTrust}";
      stateDir = "/var/lib/molten";
    };

    # Expose canonical `molten-node.service` name matching OnixOS `modules/molten-node.ncl`
    # and `benchmarks/fleet-vs-k8s/cohort.ncl`.
    systemd.services.molten.aliases = [ "molten-node.service" ];
  };
}
