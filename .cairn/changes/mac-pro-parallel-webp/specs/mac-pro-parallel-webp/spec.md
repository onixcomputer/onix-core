## ADDED Requirements

### Requirement: Opt-in parallel lossless WebP on the Mac Pro

r[onix.britton-mac-pro.parallel-webp]
The Mac Pro MUST expose its locked native WebP encoder for opt-in processing of independent RGBA images. The measured parallel recipe MUST preserve all samples, including RGB behind zero alpha, and meet the recorded time and resource bounds without changing existing defaults.

#### Scenario: Encode two lossless derivatives concurrently

- **GIVEN** two trusted RGBA inputs and distinct fresh output paths
- **WHEN** the operator starts the documented pair on the two performance-core banks
- **THEN** the files reproduce every original RGBA byte and satisfy the recorded pair bounds
