## ADDED Requirements

### Requirement: Opt-in seekable gzip packing on the Mac Pro

r[onix.britton-mac-pro.bgzf-streams] The Mac Pro MUST expose a bounded native BGZF preset that emits a gzip-compatible archive and a matching seek index in one pass. Existing gzip readers MUST recover all source bytes and indexed reads MUST recover the selected ranges with the qualified time, memory and size bounds. The workflow MUST preserve the source and not change the existing gzip or host defaults.

#### Scenario: Pack a new local archive and read a late byte range

- **GIVEN** a trusted source, a fresh destination, and the native packing preset
- **WHEN** the operator packs the source and reads a valid range using the resulting archive and index
- **THEN** the selected bytes match the source, the archive passes a complete ordinary gzip restore, and the original remains unchanged
