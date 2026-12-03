## ADDED Requirements

### Requirement: Bounded parallel SquashFS image creation on the Mac Pro

r[onix.britton-mac-pro.bounded-squashfs] The Mac Pro MUST expose the locked native `mksquashfs` and `unsquashfs` tools. The qualified two-worker Zstandard build MUST meet the image throughput and resource gates and reproduce the corresponding single-worker bytes. The generation MUST NOT change host mount, boot or filesystem policy.

#### Scenario: Build and inspect a fixed package image

- **GIVEN** a stable source tree, the documented reproducibility options, and a new output path
- **WHEN** the operator builds the image with two workers
- **THEN** its SHA-256 matches the one-worker image, it extracts to the same contents and symlinks, and it meets the measured gates
