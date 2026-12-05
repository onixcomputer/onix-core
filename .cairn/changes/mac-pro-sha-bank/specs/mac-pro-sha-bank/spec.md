## ADDED Requirements

### Requirement: Banked SHA-256 batch

r[onix.britton-mac-pro.sha-bank] The Mac Pro MUST expose `mac-pro-sha256sum` with an optional `--bank 0|1` selector, defaulting to CPUs 4–11, that keeps the existing four-worker budget, argument order, NUL-ordered manifest and fail-closed behavior. Invalid selection or operands MUST exit 64. It MUST meet the measured elapsed and CPU bounds and leave stock tools unchanged.

#### Scenario: Hash a batch on the performance bank

- **GIVEN** one or more regular files and an optional bank selector
- **WHEN** the operator runs the preset
- **THEN** the same manifest is produced on the selected bank at the qualified speedup
