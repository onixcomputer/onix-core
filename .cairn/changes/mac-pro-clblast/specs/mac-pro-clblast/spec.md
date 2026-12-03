## ADDED Requirements

### Requirement: Opt-in dense FP32 matrix multiplication on the Mac Pro GPU

r[onix.britton-mac-pro.clblast] The Mac Pro MUST expose the locked CLBlast SDK at an explicit host-local prefix. Using the existing scoped OpenCL launcher and performance-core slice, a client with render-device access MUST be able to run qualified single-precision GEMM on the physical Apple GPU with identical fixture results and lower warmed latency and process CPU time than CPU OpenBLAS. System library and ICD search paths, render permissions, graphics drivers, and CPU BLAS defaults MUST remain unchanged.

#### Scenario: Run a repeated dense FP32 multiply

- **GIVEN** a CLBlast client and existing access to the Apple renderer
- **WHEN** the client is launched through the scoped OpenCL launcher inside `macproperformance.slice` and submits the qualified FP32 GEMM with a host readback
- **THEN** the physical Apple GPU returns the expected matrix within the qualification bounds without an implicit CPU fallback
