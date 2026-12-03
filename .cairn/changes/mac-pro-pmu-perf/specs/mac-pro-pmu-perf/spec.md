## ADDED Requirements

### Requirement: Profile both Apple CPU core classes on the Mac Pro

r[onix.britton-mac-pro.cpu-pmu] The Mac Pro MUST provide the pinned `perf` command for per-process user-space cycle and instruction measurements on its existing Avalanche and Blizzard PMUs. Installing the tool MUST NOT loosen perf permissions or set a default CPU affinity.

#### Scenario: Measure the same work on performance and efficiency cores

- **GIVEN** the live CPU masks for the two Apple PMUs
- **WHEN** an unprivileged caller runs the same workload on a listed CPU from each PMU with its user-space events
- **THEN** both PMUs yield positive cycle and instruction counts and both workloads return the same output
- **AND** a non-root kernel-event request remains denied
