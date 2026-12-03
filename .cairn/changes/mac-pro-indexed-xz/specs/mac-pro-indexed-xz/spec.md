## ADDED Requirements

### Requirement: Offer opt-in indexed XZ restores on the Mac Pro

r[onix.britton-mac-pro.indexed-xz] The Mac Pro MUST expose the qualified native `pixz` tool without replacing stock xz or tar or changing resource policy.

#### Scenario: Recover one member from an indexed archive

- **GIVEN** a trusted local tar archive compressed and indexed by pixz
- **WHEN** the operator requests one member with the qualified worker setting
- **THEN** the command recovers the exact member bytes within the measured timing margin and leaves the archive unchanged
