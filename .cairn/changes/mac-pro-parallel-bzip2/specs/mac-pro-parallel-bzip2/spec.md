## ADDED Requirements

### Requirement: Parallel bzip2 restore on the Mac Pro

r[onix.britton-mac-pro.parallel-bzip2] The Mac Pro MUST expose the locked native `lbzip2` without replacing `bzip2`. An explicit two-worker restore MUST meet the qualified wall-time and resource gates for ordinary and concatenated bzip2 streams while preserving exact decoded bytes.

#### Scenario: Restore a legacy archive without repacking it

- **GIVEN** an ordinary or concatenated bzip2 archive
- **WHEN** the operator restores it with `lbzip2 -dc -n 2`
- **THEN** the decoded bytes match the stock decoder, the source is unchanged, and the qualification gates hold

#### Scenario: Reject corruption

- **GIVEN** a truncated bzip2 stream or a member with an invalid CRC
- **WHEN** the operator tries to restore it
- **THEN** the decoder reports failure instead of accepting the output as complete
