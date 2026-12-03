## ADDED Requirements

### Requirement: Opt-in Vulkan SDR grading on the Mac Pro

r[onix.britton-mac-pro.vulkan-grade]
The Mac Pro MUST expose a physical Vulkan filter preset for an operator-supplied RGB-to-RGB LUT on left-sited BT.709 limited-range 8-bit 4:2:0. The qualified path MUST retain cadence, geometry and format with the recorded CPU, throughput and fidelity bounds. It MUST NOT change existing decoding, default processing or device access.

#### Scenario: Apply an SDR grade to supported footage

- **GIVEN** tagged SDR footage, an SDR Rec.709 LUT, and existing render access
- **WHEN** the operator runs the installed Vulkan grading preset
- **THEN** the physical renderer applies the LUT and produces every frame within the recorded bounds
