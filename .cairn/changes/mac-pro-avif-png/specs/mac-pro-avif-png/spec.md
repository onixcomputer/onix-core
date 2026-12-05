## ADDED Requirements

### Requirement: Bounded AVIF-to-PNG still restore

r[onix.britton-mac-pro.avif-png] The Mac Pro MUST expose its pinned native AVIF decoder and an opt-in four-job dav1d preset using PNG compression level 3 on the first performance bank. For the qualified stills it MUST reproduce the original RGBA samples including transparent pixels, preserve stock PNG metadata, and meet the measured performance and size bounds without changing defaults.

#### Scenario: Restore a lossless RGBA still

- **GIVEN** a qualified lossless still image and a new PNG destination
- **WHEN** the operator invokes the preset on the first performance bank
- **THEN** the restored PNG retains all RGBA samples and stock decoder metadata
