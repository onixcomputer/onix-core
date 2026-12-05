## ADDED Requirements

### Requirement: Exact-pixel fast lossless intermediates

r[onix.britton-mac-pro.magicyuv] The Mac Pro MUST expose an opt-in native four-thread MagicYUV preset for one performance bank. Within the qualified SDR formats it MUST preserve decoded samples, geometry, color metadata, presentation cadence and frame-level seeking, meet the measured resource and elapsed bounds, and leave stock archive and video defaults unchanged.

#### Scenario: Encode a tagged SDR editing intermediate

- **GIVEN** a supported progressive SDR input and a MagicYUV-capable editor
- **WHEN** the operator encodes a Matroska intermediate with the preset
- **THEN** the clip decodes to the original frames and supports seeking to independently decodable frames
