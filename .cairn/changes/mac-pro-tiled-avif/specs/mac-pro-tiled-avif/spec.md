## ADDED Requirements

### Requirement: Opt-in four-worker lossless tiled AVIF on the Mac Pro

r[onix.britton-mac-pro.tiled-avif] The Mac Pro MUST expose the locked AVIF encoder and explicit four-worker options for supported lossless sRGB RGBA stills, without changing existing defaults. The qualified path MUST preserve all decoded RGBA samples, meet the recorded elapsed, CPU, memory and size bounds, and refuse an existing output path.

#### Scenario: Encode a large RGBA still using four workers

- **GIVEN** a supported 8-bit PNG still and a new output path
- **WHEN** the operator invokes the installed AVIF encoder with the preset
- **THEN** both qualified decoders restore every RGBA byte, including RGB at zero alpha
