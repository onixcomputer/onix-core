## ADDED Requirements

### Requirement: Budget Mac Pro parallel Zstandard streams

r[onix.britton-mac-pro.zstd-streams] The Mac Pro MUST provide an opt-in stdin/stdout command that uses eight compression workers to create standard-compatible independent Zstandard frames and four decode workers to restore them, preserving the stock commands and existing archive formats.

#### Scenario: Pack and restore an archive stream

- **GIVEN** a tar stream from a trusted operator
- **WHEN** the operator packs it with `mac-pro-zstd pack` and restores the result with stock Zstandard or `mac-pro-zstd restore`
- **THEN** both decoders reproduce the original bytes, and the bounded parallel path meets the measured throughput and memory gates

#### Scenario: Detect an incomplete stream

- **GIVEN** a pzstd archive truncated inside a frame
- **WHEN** the operator invokes `mac-pro-zstd restore`
- **THEN** it returns failure rather than reporting successful restoration
