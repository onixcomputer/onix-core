## ADDED Requirements

### Requirement: Offer bounded huge-page scratch for short-lived mapped-file workers

r[onix.britton-mac-pro.mmap-scratch] The Mac Pro MUST expose a root-owned opt-in tmpfs mount that may allocate 32 MiB pages for suitably sized files, without changing normal build scratch or global THP policy. The mount MUST remain unmounted unless requested and disallow executing files.

#### Scenario: Map an eligible large resident file

- **GIVEN** the optional mount is started and a large file is pre-sized before it is filled
- **WHEN** a worker maps and first touches the file
- **THEN** the mapping uses the measured huge-page path when available, preserving bytes and meeting the scoped mapping and scan gates

#### Scenario: Deploy without selecting the scratch mount

- **GIVEN** no operator requests the optional mount
- **WHEN** the host activates a generation or reaches its ordinary boot targets
- **THEN** the scratch mount is not started and the other mount and memory policies stay unchanged
