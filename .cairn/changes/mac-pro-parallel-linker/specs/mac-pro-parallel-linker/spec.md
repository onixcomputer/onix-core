## ADDED Requirements

### Requirement: Offer opt-in native parallel linking on the Mac Pro

r[onix.britton-mac-pro.parallel-linker] The Mac Pro MUST expose the qualified native `mold` and `ld.mold` without replacing the default linker or changing the build resource policy.

#### Scenario: Link a native development binary

- **GIVEN** a supported AArch64 GCC toolchain and native objects to link
- **WHEN** the operator opts in to mold with the qualified thread budget
- **THEN** the link meets the measured time gates while preserving runtime behavior and the tested loader and hardening properties
