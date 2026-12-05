## ADDED Requirements

### Requirement: Efficiency-cluster background runner

r[onix.britton-mac-pro.background] The Mac Pro MUST expose an opt-in runner that confines a command tree to efficiency CPUs 0–3 and 12–15 at low utilization and nice 10 while forwarding arguments and exit status. Under the qualified concurrent workload it MUST keep a banked foreground render within 3% of its solo time and MUST leave stock commands unchanged.

#### Scenario: Run a long job beside a foreground render

- **GIVEN** a command that can run slowly in the background
- **WHEN** it is started through the runner beside a banked render
- **THEN** the foreground render keeps its solo speed and the command's exit status is returned
