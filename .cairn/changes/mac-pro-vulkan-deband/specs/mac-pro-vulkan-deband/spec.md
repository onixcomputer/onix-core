## ADDED Requirements

### Requirement: Offer opt-in Apple GPU debanding for SDR video

r[onix.britton-mac-pro.vulkan-deband] The Mac Pro MUST expose a libplacebo debanding preset for 8-bit BT.709 SDR sources without changing stock FFmpeg, decoder allocation, display permissions or existing preview presets.

#### Scenario: Reduce CPU usage for a 4K SDR source

- **GIVEN** an operator with existing render-node access and a banded BT.709 SDR clip
- **WHEN** the operator uses the SDR debanding preset with `ffmpeg-asahi` and selects Honeykrisp
- **THEN** the Apple GPU processes every frame, preserves cadence and geometry, and meets the 4K throughput, CPU and fidelity gates
