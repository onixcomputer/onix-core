## ADDED Requirements

### Requirement: Opt-in Gaussian filtering on the Mac Pro Apple GPU

r[onix.britton-mac-pro.opencl-gaussian] The Mac Pro MUST provide a per-command launcher for the locked Rusticl Apple OpenCL device and a 7×7 Gaussian preset. The qualified 8-bit `yuv420p` pipeline MUST meet the frame, throughput, CPU-time and fidelity gates without replacing installed graphics drivers or changing device permissions or FFmpeg defaults.

#### Scenario: Free CPU time during video filtering

- **GIVEN** a readable 8-bit `yuv420p` source and existing access to the Apple renderer
- **WHEN** an operator requests the Gaussian preset through the OpenCL launcher
- **THEN** the physical GPU filters every frame within the qualified bounds, with no implicit software-path selection by the launcher
