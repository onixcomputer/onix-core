## MODIFIED Requirements

### Requirement: Low-memory NUL manifest sorting

r[onix.britton-mac-pro.manifest-sort] The Mac Pro MUST expose a sort preset that sorts NUL-separated manifests with a 128 MiB buffer inside a 1024 uclamp floor, on CPUs 4-11 with two parallel lanes by default or on both performance clusters with four parallel lanes through `--bank wide`. It MUST keep the sort arguments and output bytes unchanged and MUST NOT exceed the qualified memory bound.

#### Scenario: Sort a manifest

- **GIVEN** a NUL-separated manifest file
- **WHEN** the operator runs `mac-pro-manifest-sort --bank wide FILE`
- **THEN** the same sorted bytes appear at the clamped wide-mode savings
  within the 128 MiB buffer bound
