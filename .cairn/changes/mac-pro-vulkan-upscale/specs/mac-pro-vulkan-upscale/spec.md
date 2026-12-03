## ADDED Requirements

### Requirement: Opt-in UHD Spline36 resampling on the Mac Pro

r[onix.britton-mac-pro.vulkan-upscale]
The Mac Pro MUST expose an opt-in physical Vulkan preset to upscale square-pixel BT.709 limited-range 8-bit SDR to 3840×2160 without dropping frames or changing the input cadence. The qualified preset MUST preserve color metadata and reduce process CPU time at the specified fidelity and throughput. The system's default processing and device access MUST NOT change.

#### Scenario: An operator upscales supported footage

- **GIVEN** an operator with existing render access and tagged 1080p30 or 720p60 SDR material
- **WHEN** the operator selects the Vulkan upscale preset
- **THEN** the physical Apple GPU renders each output frame while meeting the recorded CPU, cadence, and fidelity bounds
