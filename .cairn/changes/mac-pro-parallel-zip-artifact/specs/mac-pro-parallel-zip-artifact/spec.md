## ADDED Requirements

### Requirement: Opt-in parallel ZIP creation for single artifacts

r[onix.britton-mac-pro.parallel-zip-artifact]
The Mac Pro MUST expose a qualified argument file for packing a single regular file as a standard, independently readable Deflate ZIP with the existing ARM-optimized pigz. The preset MUST meet the recorded elapsed, CPU, size, and memory gates on both fixtures. It MUST NOT change defaults or mutate the input.

#### Scenario: Pack one artifact for a ZIP reader

- **GIVEN** an existing quiescent regular file and a fresh output location
- **WHEN** the operator uses the installed argument file with the existing native writer
- **THEN** an independent ZIP reader recovers the named file with its exact bytes within the recorded bounds
