## ADDED Requirements

### Requirement: Offer cache-bypassing copies to the internal Apple NVMe

r[onix.britton-mac-pro.nvme-write] The Mac Pro MUST provide an opt-in command that copies a regular input file to a new file on the internal root filesystem using direct writes for its aligned portion. It MUST preserve all bytes and publish without replacing an existing name. It MUST NOT change the system's mount or NVMe queue policy.

#### Scenario: Copy a large file with an unaligned tail

- **GIVEN** a stable regular input open at offset zero and a new name on the internal ext4 filesystem
- **WHEN** the operator runs `mac-pro-nvme-write`
- **THEN** it publishes the complete file, preserves the tail and meets the synchronized throughput and destination residency gates

#### Scenario: Reject an unsupported copy

- **GIVEN** non-regular input, a destination outside the internal filesystem, or an existing destination entry
- **WHEN** the operator requests the copy
- **THEN** the command fails without replacing an existing file or publishing a partial copy
