## ADDED Requirements

### Requirement: Opt-in parallel ZIP extraction

r[onix.britton-mac-pro.zip-restore] The Mac Pro MUST expose the locked AArch64 RIPUnzip command without replacing other archivers or changing host defaults. The four-worker recipe for trusted multi-member local ZIPs MUST meet the elapsed, CPU and memory bounds while restoring the qualified member names, contents and executable mode and leaving the archive unchanged.

#### Scenario: Restore an independent-member local artifact bundle

- **GIVEN** a trusted ZIP with multiple independent regular-file members and a new private destination
- **WHEN** the operator runs the documented four-worker restore
- **THEN** all files from the qualified workload match the original tree and content digests within the recorded elapsed and resource bounds

#### Scenario: Reject a truncated archive

- **GIVEN** a truncated copy of a qualified ZIP without a complete central directory
- **WHEN** the operator runs the restore
- **THEN** it returns nonzero
