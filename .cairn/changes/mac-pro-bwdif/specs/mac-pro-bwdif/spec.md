## ADDED Requirements

### Requirement: Bounded native BWDIF

r[onix.britton-mac-pro.bwdif] The Mac Pro MUST expose an opt-in native FFmpeg BWDIF preset for four filter threads on the first performance bank. It MUST preserve native BWDIF field order, exact pixel output, progressive frame cadence and qualified resource bounds without changing stock FFmpeg or system CPU policy.

#### Scenario: Convert a tagged interlaced clip to field-rate progressive video

- **GIVEN** a qualified interlaced clip with correct field-order metadata
- **WHEN** the operator runs FFmpeg on the first performance bank with the installed preset
- **THEN** the original BWDIF filter produces the same two progressive frames per input frame within the measured bounds
