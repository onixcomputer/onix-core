## ADDED Requirements

### Requirement: Banked unsharp preset

r[onix.britton-mac-pro.sharpen] The Mac Pro MUST expose an opt-in four-thread unsharp preset on the first performance bank with fixed 5×5 luma and 3×3 chroma kernels. It MUST preserve stock frames and meet the measured elapsed, CPU and memory bounds while leaving stock FFmpeg unchanged.

#### Scenario: Sharpen a clip for encoding

- **GIVEN** a progressive clip and the installed options file
- **WHEN** the operator runs FFmpeg on CPUs 4–11 with those options
- **THEN** the sharpened frames match stock unsharp at the qualified speedup
