## ADDED Requirements

### Requirement: Opt-in disjoint CPU banks for paired HEVC software encoding

r[onix.britton-mac-pro.hevc-banks] The Mac Pro MUST expose two opt-in CPU slices each restricted by the kernel to a distinct eight-core Avalanche bank, and an explicit x265 budget for eight pool workers and four frame threads. The qualified paired 1080p Main and Main 10 workload MUST reduce CPU time within the elapsed, memory and size bounds without changing decoded pixels, frame cadence or tested color signaling. The change MUST NOT start a job automatically or change existing affinity or encoding defaults.

#### Scenario: Run two HEVC video encodes together

- **GIVEN** two supported framesets, valid output paths and authorization to launch transients
- **WHEN** each software encoder is started in a different slice with the worker budget
- **THEN** neither encoder can widen its effective CPU mask beyond its bank, and both outputs meet the measured CPU, media and resource gates
