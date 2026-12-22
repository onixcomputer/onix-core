# Declarative Aspen Fabric control-plane and Liquid Compute service modules:
# - vault (`onix.aspenFabric.vault`)
# - world-commit rollout actor (`onix.aspenFabric.rolloutActor`)
# - compute offer publisher & reservation actuator (`services.aspen-compute-agent`)
# - CAS/Redb + CoW workspace sync gateway (`services.aspen-vcs-gateway`)
#
# Imported on all 5 fleet hosts (`britton-desktop`, `aspen1`, `aspen2`, `aspen3`
# via `modules/kiln-fleet/agent-host.nix`, and `britton-mac-pro` via
# `machines/britton-mac-pro/configuration.nix`).
# `services.onix-mesh` continuity defaults live in `modules/rex/onix-mesh.nix`
# (imported by `modules/rex/nixos.nix` and `modules/rex/shared.nix`) so unit
# names are owned in exactly one place without duplication.
{ lib, ... }:
{
  imports = [
    ./vault.nix
    ./rollout-actor.nix
    ./compute-agent.nix
    ./vcs-gateway.nix
  ];

  services.aspen-compute-agent.enable = lib.mkDefault true;
  services.aspen-vcs-gateway.enable = lib.mkDefault true;
}
