## ADDED Requirements

### Requirement: Provide bounded opt-in RAM scratch for native Nix builds

r[onix.britton-mac-pro.ram-build-scratch] The Mac Pro MUST expose a root-owned tmpfs workspace with 24 GiB and inode limits for an explicit Nix `build-dir` override. The normal workspace, sandbox, and on-disk store MUST remain unchanged.

#### Scenario: Stage a build tree in RAM

- **GIVEN** a trusted operator selects the mounted RAM workspace for a native daemon build
- **WHEN** the build prepares a metadata-heavy tree in its sandbox
- **THEN** temporary files use tmpfs, the completed output enters the normal store, and the measured workload meets the digest and elapsed-time gates
