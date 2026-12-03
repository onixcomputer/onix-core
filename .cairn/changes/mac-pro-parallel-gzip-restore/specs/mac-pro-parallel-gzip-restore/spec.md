## ADDED Requirements

### Requirement: Parallel restore of regular gzip files on the Mac Pro

r[onix.britton-mac-pro.parallel-gzip-restore] The Mac Pro MUST expose an opt-in command that decodes a regular gzip file to stdout with four decode workers, verifies the member CRCs, and preserves the source file. Existing gzip and libdeflate commands MUST remain unchanged.

#### Scenario: Restore a known large archive

- **GIVEN** a regular gzip file produced by gzip or pigz
- **WHEN** the operator runs `mac-pro-gunzip-parallel` on the file
- **THEN** the complete output matches the original archive and meets the qualified wall-time and memory gates

#### Scenario: Reject an invalid restore

- **GIVEN** a truncated or CRC-corrupt gzip, a missing file, or a nonregular input
- **WHEN** the operator requests a restore
- **THEN** the command returns a nonzero status without modifying the input
