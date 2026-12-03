## ADDED Requirements

### Requirement: Provide opt-in direct streams from the internal NVMe

r[onix.britton-mac-pro.nvme-direct-stream] The Mac Pro MUST offer an opt-in command that reads one regular file from the internal root filesystem with direct I/O and streams the original bytes. The command MUST NOT alter the global queue policy or intentionally discard existing cached input pages.

#### Scenario: Read a one-use cold artifact

- **GIVEN** a large cold file on the internal NVMe including a partial final block
- **WHEN** an operator invokes `mac-pro-nvme-read`
- **THEN** the command writes the exact bytes and meets the physical throughput and cache-retention gates

#### Scenario: Reject unsupported input

- **GIVEN** a missing file, a device, a directory or a file on another filesystem
- **WHEN** a user requests a direct stream
- **THEN** the command reports failure without streaming it
