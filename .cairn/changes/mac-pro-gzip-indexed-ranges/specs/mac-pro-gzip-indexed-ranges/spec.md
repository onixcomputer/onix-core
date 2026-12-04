## ADDED Requirements

### Requirement: Opt-in indexed gzip range reads

r[onix.britton-mac-pro.gzip-indexed-ranges] The Mac Pro MUST expose opt-in presets for creating a CRC-checked gzip index and for reading byte ranges using the matching local index. With an unchanged archive, indexed reads MUST match an uncompressed reference within the qualified time, CPU, memory and sidecar-size bounds and reduce cold NVMe read traffic and source cache residency by at least 80% on the qualification fixtures. The change MUST NOT rewrite the archive or change the existing restore commands or host policy.

#### Scenario: Read several late byte ranges from a verified local gzip archive

- **GIVEN** a trusted, unchanged local gzip archive and a sidecar produced by the verified index preset
- **WHEN** the operator requests valid uncompressed byte ranges with the range preset
- **THEN** the returned bytes match those ranges in request order without a full restore, and the source remains unchanged
