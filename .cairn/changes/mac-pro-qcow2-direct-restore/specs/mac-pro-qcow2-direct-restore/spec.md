## ADDED Requirements

### Requirement: Opt-in direct sparse restore on the internal NVMe

r[onix.britton-mac-pro.qcow2-direct-restore] The Mac Pro MUST expose an explicit direct-output QCOW2-to-raw preset for the existing native tool. A synchronized restore on internal ext4 MUST retain the qualified content, logical sparse ranges, and resource bounds, with at most one resident output page before verification reads. The change MUST NOT alter host I/O policy, existing archiving options, or default restore behavior.

#### Scenario: Restore a standalone local archive for later use

- **GIVEN** a trusted, offline QCOW2 archive and a fresh destination on internal ext4
- **WHEN** the operator uses the documented direct-output recipe
- **THEN** the synchronized raw file matches the qualified byte and sparse-layout references without retaining the buffered copy's cache footprint
