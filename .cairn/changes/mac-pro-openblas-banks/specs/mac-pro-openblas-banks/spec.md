## ADDED Requirements

### Requirement: Offer disjoint performance-core placement for paired OpenBLAS jobs

r[onix.britton-mac-pro.openblas-banks] The Mac Pro MUST offer two opt-in eight-thread performance-core banks and retain the ordinary launcher and host CPU policy.

#### Scenario: Run independent batches on separate banks

- **GIVEN** two independent jobs using the pinned OpenMP OpenBLAS backend and access to both CPU masks
- **WHEN** the operator starts bank 0 and bank 1 through the launcher
- **THEN** the jobs start on disjoint performance-core masks and meet the measured timing, CPU cost and numerical gates
