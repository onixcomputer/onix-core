## ADDED Requirements

### Requirement: Bounded native SquashFS restoration

r[onix.britton-mac-pro.squashfs-restore] The Mac Pro MUST expose an opt-in native SquashFS restore command with four decompression workers, a 64 MiB cache budget and affinity to the first performance bank. For the qualified fixtures it MUST preserve file contents and metadata supported by unprivileged extraction, meet the measured resource and elapsed bounds, return nonzero on extraction errors, refuse an existing destination, and leave stock tools and policy unchanged.

#### Scenario: Restore a local package image

- **GIVEN** a trusted readable SquashFS image and a new output path
- **WHEN** the operator invokes the bounded restore command
- **THEN** the normal native extractor restores the tree within the preset worker and cache budgets
