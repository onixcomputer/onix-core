## ADDED Requirements

### Requirement: Opt-in parallel Brotli encoding on the Mac Pro

r[onix.britton-mac-pro.parallel-brotli] The Mac Pro MUST expose the locked native Brotli encoder without changing default encoding or service policy. Two independent files encoded concurrently MUST reproduce their serial compressed bytes in the qualified recipe, restore exactly, and meet the recorded time and resource bounds.

#### Scenario: Compress two independent assets

- **GIVEN** two trusted input files and distinct fresh output paths
- **WHEN** the operator runs the documented native Brotli jobs concurrently
- **THEN** both streams restore every input byte within the measured pair budget
