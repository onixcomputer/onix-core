## ADDED Requirements

### Requirement: Prefer other runnable workloads to saturated builds

r[onix.britton-mac-pro.nix-build-weight] The Mac Pro MUST use CPU weight 50 for the Nix daemon and its local builds. It MUST NOT add a CPU quota or change existing affinity, build budgets or I/O priority.

#### Scenario: Saturated local compilation

- **GIVEN** local compiler workers inherit their service's CPU cgroup and another runnable service has the default weight
- **WHEN** both services contend for CPU time
- **THEN** the benchmark shows faster foreground completion under the admitted compile-throughput margins, with no hard cap when the other service is idle
