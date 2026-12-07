## ADDED Requirements

### Requirement: Restricted native AArch64 Nix builder on the Mac Pro

r[onix.britton-mac-pro.aarch64-builder] `britton-mac-pro` MUST expose a dedicated non-root `nix-builder` system user restricted to `nix-daemon --stdio` via SSH `ForceCommand`, authorizing only per-machine `nix-builder-ssh` public keys of admitted non-worker clients and adding `nix-builder` to `nix.settings.trusted-users`.

#### Scenario: Authorized client runs a native AArch64 build without shell access

- **GIVEN** `britton-mac-pro` is running the updated NixOS configuration
- **WHEN** `britton-desktop` connects as `nix-builder@100.106.23.67` over `ssh-ng://`
- **THEN** `nix-daemon --stdio` serves the `aarch64-linux` build and non-daemon commands cannot open an interactive shell

### Requirement: Harmonia binary cache trust on the Mac Pro

r[onix.britton-mac-pro.harmonia-substituter] `britton-mac-pro` MUST configure `http://100.100.103.95:5000` as an extra substituter and trust the fleet's per-machine Nix signing public keys.

#### Scenario: Mac Pro substitutes signed fleet closures from Harmonia

- **GIVEN** `britton-mac-pro` evaluates or builds a closure already cached on `aspen1` Harmonia
- **WHEN** `nix-daemon` resolves substituters
- **THEN** it queries `http://100.100.103.95:5000` and verifies signatures against the fleet's public signing keys

### Requirement: Fleet remote-builder target for the Mac Pro

r[onix.britton-mac-pro.remote-builder-target] `inventory/tags/builder-targets.ncl` MUST advertise `britton-mac-pro` (`100.106.23.67`, `nix-builder`, `aarch64-linux`) only to non-worker clients (`britton-desktop`, `aspen3`, `bonsai`, `britton-fw`) with its verified Ed25519 host key pinned in `knownHosts`.

#### Scenario: Non-worker clients route AArch64 builds while farm workers stay non-recursive

- **GIVEN** the fleet flake evaluates all `remote-builders` machines
- **WHEN** `builder-no-self` inspects `nix.buildMachines` and `programs.ssh.knownHosts`
- **THEN** `britton-desktop`, `aspen3`, `bonsai`, and `britton-fw` list `britton-mac-pro` for `aarch64-linux` with a pinned Ed25519 host key, and `aspen1`/`aspen2` keep zero remote builders
