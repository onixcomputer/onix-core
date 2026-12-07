## Why

The fleet's Linux build farm (`aspen1`/`aspen2`) serves `x86_64-linux` only, leaving `britton-desktop`, `aspen3`, `bonsai`, and `britton-fw` with no native `aarch64-linux` remote builder. Meanwhile `britton-mac-pro` sits nearly idle with 24 Apple Silicon cores, 189 GiB RAM, 3.5 TB free NVMe, and WASM-enabled Nix 2.36.0.

## What Changes

- Add a dedicated non-root `nix-builder` system user on `britton-mac-pro` locked to `nix-daemon --stdio` via `ForceCommand`, authorizing only the per-machine `nix-builder-ssh` keys of non-worker fleet clients (`britton-desktop`, `aspen3`, `bonsai`, `britton-fw`) with `restrict`, and add `nix-builder` to `nix.settings.trusted-users`.
- Configure `britton-mac-pro` to pull from Harmonia (`http://100.100.103.95:5000`) and trust the fleet's per-machine Nix signing public keys.
- Register `britton-mac-pro` (`100.106.23.67`, `ssh-ng`, `nix-builder`, `aarch64-linux`) in `inventory/tags/builder-targets.ncl` for the four non-worker clients, pin its verified Ed25519 host public key in `vars/per-machine/britton-mac-pro/openssh/ssh.id_ed25519.pub/value`, and verify routing plus farm non-recursion in `flake-outputs/_builder-checks.nix`.

## Impact

Root SSH on `britton-mac-pro` stays restricted solely to the fleet operator key; `aspen1` and `aspen2` keep zero remote builders so build-farm non-recursion is preserved. No Clan SOPS secrets are added to `britton-mac-pro`.
