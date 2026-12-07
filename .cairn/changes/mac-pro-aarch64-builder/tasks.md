## Implementation

- [x] [serial] Add `nix-builder` restricted SSH user, `trusted-users`, and Harmonia substituter/keys to `machines/britton-mac-pro/configuration.nix`. r[onix.britton-mac-pro.aarch64-builder] r[onix.britton-mac-pro.harmonia-substituter]
- [x] [serial] Pin `britton-mac-pro`'s Ed25519 host public key, register it in `inventory/tags/builder-targets.ncl`, and add positive assertions to `flake-outputs/_builder-checks.nix`. r[onix.britton-mac-pro.remote-builder-target]

## Verification

- [x] [serial] Run `builder-no-self` check and evaluate `britton-mac-pro` and `britton-desktop` configurations. r[onix.britton-mac-pro.remote-builder-target]
- [ ] [serial] Deploy `britton-mac-pro` from `main` and qualify live `ssh-ng://nix-builder@100.106.23.67` builds and `ForceCommand` isolation. r[onix.britton-mac-pro.aarch64-builder] r[onix.britton-mac-pro.harmonia-substituter]
