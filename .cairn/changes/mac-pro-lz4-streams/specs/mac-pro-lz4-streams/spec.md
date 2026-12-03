## ADDED Requirements

### Requirement: Bounded parallel LZ4 stream packing on the Mac Pro

r[onix.britton-mac-pro.lz4-streams] The Mac Pro MUST offer an opt-in stdin/stdout command for packing and restoring standard checksummed LZ4 frames. Packing MUST use a measured fixed worker count and lower median wall time on both archive fixtures and on their concurrent batch without exceeding the qualification memory or archive size bounds. The stock decoder MUST restore the original bytes and reject damaged frames; existing compression and system defaults MUST remain unchanged.

#### Scenario: Pack a large temporary archive and restore it later

- **GIVEN** a readable tar stream
- **WHEN** an operator packs it with `mac-pro-lz4 pack` and later runs `mac-pro-lz4 restore` on the resulting stream
- **THEN** the stock LZ4 decoder accepts the frame and returns the exact original tar bytes, with a nonzero exit status for a truncated frame or checksum failure
