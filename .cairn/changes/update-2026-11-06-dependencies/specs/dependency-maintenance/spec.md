# Dependency Maintenance Specification

## ADDED Requirements

### Requirement: Lock refreshes preserve reviewed compatibility boundaries

r[onix.dependencies.refresh] A general dependency refresh MUST resolve moving references from the repository's declared inputs while retaining explicit immutable revisions, release tags, package-version constraints, and unrelated pending changes unless the operator explicitly requests their migration.

#### Scenario: A reviewed input is intentionally fixed

r[onix.dependencies.refresh.pins]
- GIVEN a flake input is pinned to an exact revision or release tag, or a package has an explicit version constraint
- WHEN the repository performs a general dependency refresh
- THEN the reviewed identity or constraint remains unchanged
- AND moving input revisions are recorded before and after the refresh

### Requirement: Development locks follow the root dependency graph

r[onix.dependencies.coherence] The standalone development environment MUST resolve its declared `onix-core` follows against the refreshed root dependency graph using a native lock operation rather than manually transplanting lock nodes.

#### Scenario: Root dependencies advance

r[onix.dependencies.coherence.follows]
- GIVEN `devenv.yaml` follows selected root flake inputs
- WHEN both dependency locks are refreshed
- THEN those standalone development dependencies resolve to the same locked identities as their root counterparts
- AND the standalone environment retains its declared DGX machine canary

### Requirement: Verification distinguishes evaluation from deployment

r[onix.dependencies.verification] Dependency maintenance MUST record exercised consumer evaluation and a real local tool smoke scenario, and MUST distinguish those results from machine activation or fleet runtime verification.

#### Scenario: Dependency maintenance completes without deployment

r[onix.dependencies.verification.scope]
- GIVEN dependency locks have been refreshed
- WHEN the change's verification is recorded
- THEN the record identifies commands, exit codes, changed input identities, and unresolved unrelated findings
- AND it does not claim a machine was deployed or a service was restarted unless that action was separately authorized and observed

### Requirement: Compatibility repairs preserve configured consumer behavior

r[onix.dependencies.compatibility] Repairs required by refreshed upstream interfaces MUST preserve existing scheduler policy, language-server availability, Grafana asset integrity, supported desktop application availability, and native Spark filesystem selection rather than disabling the affected consumer or weakening its admission checks.

#### Scenario: Scheduler and editor interfaces are retired

r[onix.dependencies.compatibility.tools]
- GIVEN updated nixpkgs removes `services.scx` and the archived `ltex-ls` package
- WHEN their consumers migrate to the supported loader and `ltex-ls-plus`
- THEN the desktop retains stock scheduling and other performance-tuned hosts retain `scx_bpfland`
- AND the editor configuration selects a runnable replacement language-server executable

#### Scenario: Grafana advances without email asset changes

r[onix.dependencies.compatibility.grafana]
- GIVEN the refreshed Grafana package has a new version but byte-identical generated email assets
- WHEN the typed source manifest and generated JSON record the reviewed package version
- THEN packaged file-count, BLAKE3, and tamper-rejection checks remain enforced
- AND the unchanged assets are not modified merely to produce a diff

#### Scenario: Native Spark root selection moves to systemd initrd

r[onix.dependencies.compatibility.root]
- GIVEN the DGX filesystem is mounted at `/sysroot`
- WHEN the root-selection service runs before root-fs admission and fstab parsing
- THEN a missing NixOS root marker fails before moving any mount
- AND a marked root retains DGX OS at `/mnt/dgx-os` with the original `/nix` and `/home` data shared through real bind mounts
- AND the external GRUB and trial-revert policies remain unchanged

#### Scenario: A desktop application's former runtime reaches end of life

r[onix.dependencies.compatibility.desktop]
- GIVEN the creative profiles' Penpot package depends on EOL Electron 42
- WHEN the operator approves packaging upstream Penpot Desktop 1.0.1 with supported Electron 45 through onixpkgs
- THEN the package-only change is built and its real isolated desktop surface is observed before publication
- AND both affected workstation configurations evaluate without an insecure-package exception
- AND both consumer locks select the exact published package revision while unrelated package bases and pending changes are preserved


