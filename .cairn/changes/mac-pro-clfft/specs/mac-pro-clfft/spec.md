## ADDED Requirements

### Requirement: Opt-in Apple GPU batched 2D transforms

r[onix.britton-mac-pro.clfft] The Mac Pro MUST expose the locked clFFT SDK at an explicit host-local prefix. With the existing OpenCL launcher and performance-core slice, the physical Apple GPU MUST run the qualified batched FP32 2D forward transforms within the numerical and performance bounds. The system MUST NOT change FFTW, graphics, process defaults, library discovery, or render permissions globally.

#### Scenario: Transform a batch of complex images

- **GIVEN** an OpenCL client, existing renderer access and a baked clFFT image plan
- **WHEN** the client submits a qualified batch with an explicit readback
- **THEN** the physical GPU returns all complex components within the reference error and measured latency bounds without an implicit CPU fallback
