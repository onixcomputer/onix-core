## MODIFIED Requirements

### Requirement: Low-memory NUL manifest sorting

r[onix.britton-mac-pro.manifest-sort] The Mac Pro MUST expose a sort preset that sorts NUL-separated manifests on CPUs 4–11 with two parallel lanes and a 128 MiB buffer, inside a 1024 uclamp floor. It MUST keep the sort arguments, memory bound and output bytes unchanged.

#### Scenario: Sort a manifest

- **GIVEN** a NUL-separated manifest file
- **WHEN** the operator runs `mac-pro-manifest-sort FILE`
- **THEN** the same sorted bytes appear at the clamped wall and CPU
