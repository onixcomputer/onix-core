## ADDED Requirements

### Requirement: Opt-in lossless JPEG rotation

r[onix.britton-mac-pro.lossless-jpeg-rotate]
The Mac Pro MUST expose the locked native jpegtran without changing existing image-processing defaults. The qualified clockwise recipe MUST retain the original quantized coefficients and ICC data, refuse incomplete edge blocks and existing output, and meet the measured timing and resource bounds.

#### Scenario: Rotate a block-aligned JPEG without recompression

- **GIVEN** a trusted block-aligned JPEG and a fresh derivative path
- **WHEN** the operator runs the installed strict clockwise transform
- **THEN** the file rotates with recoverable coefficients and unchanged ICC bytes within the recorded bounds
