## ADDED Requirements

### Requirement: Offer opt-in fast gzip restores on the Mac Pro

r[onix.britton-mac-pro.fast-gzip-restore] The Mac Pro MUST expose the pinned native `libdeflate-gunzip` without replacing stock gzip tools or changing default system policy.

#### Scenario: Recover a bounded local artifact

- **GIVEN** a trusted single-member gzip file with a known decoded size that fits in memory
- **WHEN** the operator runs the qualified decoder with `-dc`
- **THEN** it preserves the input and recovers the original bytes within the measured time and cycle margins
