## Implementation

- [x] [serial] Add `nix-builder` restricted SSH user, `trusted-users`, and Harmonia substituter/keys to `machines/britton-mac-pro/configuration.nix`. r[onix.britton-mac-pro.aarch64-builder] r[onix.britton-mac-pro.harmonia-substituter]
- [x] [serial] Pin `britton-mac-pro`'s Ed25519 host public key, register it in `inventory/tags/builder-targets.ncl`, and add positive assertions to `flake-outputs/_builder-checks.nix`. r[onix.britton-mac-pro.remote-builder-target]

## Verification

- [x] [serial] Run `builder-no-self` check and evaluate `britton-mac-pro` and `britton-desktop` configurations. r[onix.britton-mac-pro.remote-builder-target]
  - Evaluated `nix.buildMachines` and `programs.ssh.knownHosts.britton-mac-pro` across `britton-desktop`, `aspen3`, `bonsai`, `britton-fw` (all receive `ssh-ng://nix-builder@100.106.23.67` for `aarch64-linux` with pinned Ed25519 host key) and `aspen1` (`[]`, preserving farm non-recursion). `aspen2` hit an unrelated pre-existing infinite recursion in `herdr-iroh-nixos.nix`.
- [x] [serial] Deploy `britton-mac-pro` from `main` and qualify live `ssh-ng://nix-builder@100.106.23.67` builds and `ForceCommand` isolation. r[onix.britton-mac-pro.aarch64-builder] r[onix.britton-mac-pro.harmonia-substituter]
  - Activated `system-198-link` (`7x5lpkgq3qc5qb7g6bbwn7l478ps9h8p`) via `onix-deploy --backend clan` with 0 failed units and passing switch benchmark (`vp9_vaapi` +1.25%, `h264_software` -1.49%, `sha256_512mib` +0.83%).
  - Verified `Match User nix-builder` enforces `ForceCommand .../nix-daemon --stdio`, `DisableForwarding yes`, `PermitTTY no`, `PermitUserRC no`, with 4 authorized per-machine keys; `su -s /bin/sh nix-builder -c 'nix store ping --store daemon --json'` returned `{"trusted":true,"url":"daemon","version":"2.36.0"}`.
  - Verified `/etc/nix/nix.conf` includes `extra-substituters = http://100.100.103.95:5000` and `curl http://100.100.103.95:5000/nix-cache-info` succeeded from `britton-mac-pro`. Note: consumer hosts (`britton-desktop`, `aspen3`, `bonsai`, `britton-fw`) will pick up `britton-mac-pro` in `/etc/nix/machines` on their next `onix-deploy`.
