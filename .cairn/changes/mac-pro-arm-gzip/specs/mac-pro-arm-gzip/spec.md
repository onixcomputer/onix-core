## ADDED Requirements

### Requirement: Offer opt-in ARM-optimized gzip compression

r[onix.britton-mac-pro.arm-gzip] The Mac Pro MUST expose `mac-pro-pigz-fast` linked to zlib-ng's zlib-compatible library without changing the stock gzip tools or the host-wide library selection.

#### Scenario: Compress a stream with stock gzip interoperability

- **GIVEN** a tar archive or a structured log and a workload that tolerates slightly larger output
- **WHEN** the operator compresses it with `mac-pro-pigz-fast -6`
- **THEN** stock gzip decodes the original bytes and the command meets the hardware timing and size gates

#### Scenario: Read a corrupt gzip member

- **GIVEN** a gzip member with an altered CRC
- **WHEN** the operator asks `mac-pro-pigz-fast` to check the stream
- **THEN** the command reports an integrity failure
