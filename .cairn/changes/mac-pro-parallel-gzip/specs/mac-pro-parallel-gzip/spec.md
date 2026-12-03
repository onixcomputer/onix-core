## ADDED Requirements

### Requirement: Offer opt-in parallel gzip on the Mac Pro

r[onix.britton-mac-pro.parallel-gzip] The Mac Pro MUST expose the qualified native `pigz` without replacing stock `gzip` or changing existing CPU and storage settings.

#### Scenario: Compress a native artifact archive

- **GIVEN** an operator uses the existing performance-core slice and a large artifact archive
- **WHEN** the operator compresses the archive using the qualified worker count
- **THEN** compression satisfies the measured size and timing margins and stock gzip recovers the original bytes
