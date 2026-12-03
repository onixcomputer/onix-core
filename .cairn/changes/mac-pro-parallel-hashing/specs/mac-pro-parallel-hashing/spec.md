## ADDED Requirements

### Requirement: Expose native parallel file checksums on the Mac Pro

r[onix.britton-mac-pro.parallel-hashing] The Mac Pro MUST expose the pinned native `b3sum` for opt-in parallel file hashing without changing existing SHA-256 tools, CPU placement or NVMe policy.

#### Scenario: Hash a large file on the performance cores

- **GIVEN** the operator uses the existing performance-core slice and a readable large regular file
- **WHEN** `b3sum` hashes the file with the qualified worker count
- **THEN** the digest matches the single-worker digest and the measured throughput meets the qualification margins
