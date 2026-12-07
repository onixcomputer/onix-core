## Design

### Restricted remote builder access

`britton-mac-pro` retains its root-only operator key from enrollment. Remote `aarch64-linux` builds connect as a dedicated `nix-builder` system user over Tailscale (`100.106.23.67`). Each authorized key entry comes directly from a consumer's per-machine `vars/per-machine/<host>/nix-builder-ssh/id_ed25519.pub/value` file prefixed with `restrict`, and `Match User nix-builder` enforces `ForceCommand /run/current-system/sw/bin/nix-daemon --stdio`, `DisableForwarding yes`, `PermitTTY no`, and `PermitUserRC no`. `nix.settings.trusted-users` includes `nix-builder` so `ssh-ng://` store uploads and builds succeed without granting shell access.

### Fleet routing and non-recursion

`inventory/tags/builder-targets.ncl` declares `britton-mac-pro` with `systems = ["aarch64-linux"]`, `maxJobs = 6`, `speedFactor = 10`, `supportedFeatures = ["nixos-test", "benchmark", "big-parallel", "kvm"]`, and `allowedConsumers = ["britton-desktop", "aspen3", "bonsai", "britton-fw"]`. Excluding `aspen1` and `aspen2` preserves the `nix-build-farm` non-recursion invariant verified by `flake-outputs/_builder-checks.nix`. Storing the non-secret native host public key at `vars/per-machine/britton-mac-pro/openssh/ssh.id_ed25519.pub/value` lets `lib/ssh-host-keys.nix` populate `programs.ssh.knownHosts` automatically on every consumer.

### Binary cache trust

`britton-mac-pro` adds `http://100.100.103.95:5000` (Harmonia over Tailscale IP, avoiding mDNS) to `nix.settings.extra-substituters` and loads all existing `vars/per-machine/*/nix-signing-key/key.pub/value` public keys into `nix.settings.trusted-public-keys`.

## Verification

1. `nix build --option builders '' .#checks.x86_64-linux.builder-no-self` confirms `britton-desktop`, `aspen3`, `bonsai`, and `britton-fw` receive `britton-mac-pro` (`100.106.23.67`, `ssh-ng`, `nix-builder`, `aarch64-linux`, pinned Ed25519 host key) while `aspen1` and `aspen2` keep zero remote builders.
2. Live check from `britton-desktop` using its `nix-builder-ssh` key confirms `nix store ping` and a native `aarch64-linux` derivation build succeed over `ssh-ng://nix-builder@100.106.23.67`, while interactive command execution is rejected by `ForceCommand`.
