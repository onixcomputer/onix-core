## ADDED Requirements

### Requirement: OnixOS aspen3 installs the Antigravity CLI

r[onix.onixos.aspen3.antigravity_cli] When aspen3 runs OnixOS, its system profile MUST provide `agy` from the `antigravity-cli` store path that the pinned llm-agents input builds. The path MUST come from the host package index, and the host MUST NOT need Nix to run it.

#### Scenario: agy is on the OnixOS system PATH

r[onix.onixos.aspen3.antigravity_cli.path]
- GIVEN aspen3 running an OnixOS generation built from `onixos/host/aspen3-inventory.ncl`
- WHEN a login shell resolves `agy`
- THEN it MUST resolve to `/run/current-system/sw/bin/agy`, which links into the index's `antigravity-cli` store path
- AND `agy --help` MUST succeed

#### Scenario: The lock entry describes the indexed path

r[onix.onixos.aspen3.antigravity_cli.locked]
- GIVEN aspen3's package index and catalog lock
- WHEN their `antigravity-cli` entries are compared with the store path's NAR serialization
- THEN both MUST name the same store path
- AND the lock's BLAKE3 and NAR hash MUST equal the digests of that NAR
