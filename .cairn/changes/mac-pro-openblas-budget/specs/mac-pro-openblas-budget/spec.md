## ADDED Requirements

### Requirement: Offer an opt-in OpenMP budget for native matrix jobs

r[onix.britton-mac-pro.openblas-budget] The Mac Pro MUST expose an opt-in launcher for the qualified per-command OpenMP budget without changing unwrapped process, build or CPU policy defaults.

#### Scenario: Run two native OpenBLAS batches

- **GIVEN** two independent medium-sized matrix jobs using the pinned OpenMP OpenBLAS backend
- **WHEN** the operator invokes each job with the Mac Pro launcher
- **THEN** the jobs use the qualified team size and meet the paired time, CPU cost, solo and numerical parity gates
