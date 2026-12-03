## ADDED Requirements

### Requirement: Opt into the Mac Pro's performance cores

r[onix.britton-mac-pro.performance-slice] The Mac Pro MUST provide `macproperformance.slice` for opt-in jobs on the sixteen Avalanche cores. It MUST NOT change the default CPU mask, frequency policy, permissions, or existing unit placement.

#### Scenario: Run a fixed-thread encode on the performance cores

- **GIVEN** a J180d with the qualified core topology and a fixed-thread H.264 encoder
- **WHEN** the operator starts the encoder in `macproperformance.slice`
- **THEN** the encoder and its descendants can run only on CPUs 4–11 and 16–23 and emit the same bitstream as the unrestricted encoder
- **AND** the loaded median elapsed time falls by at least 8% and the idle median rises by no more than 5% in the qualified workload
