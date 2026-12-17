# p2p-builder-pool.ncl's interface.packages names onix-core-mantle-p2p-hook
# (from inputs.mantle) and onix-core-nix (the host's nixVersions.latest
# package from shared-nix.nix's overlay) for systemd PATH and closure tracking.
{ inputs, ... }:
{
  overlays = [
    (final: _prev: {
      onix-core-mantle-p2p-hook =
        inputs.mantle.packages.${final.stdenv.hostPlatform.system}.mantle-p2p-hook;
      onix-core-nix = final.nixVersions.latest;
    })
  ];
}
