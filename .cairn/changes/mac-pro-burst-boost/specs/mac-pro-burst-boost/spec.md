## ADDED Requirements

### Requirement: Boost an explicitly selected CPU workload

r[onix.britton-mac-pro.burst-boost] The Mac Pro MUST expose an opt-in launcher that applies a minimum scheduler utilization hint of 768 out of 1024 to the requested command without changing affinity, the utilization ceiling, privileges, system governor, or default workload placement.

#### Scenario: Run a burst-sensitive command

- **GIVEN** a caller on the Mac Pro uses the launcher with a command
- **WHEN** the command runs
- **THEN** its task minimum is 768 while the caller's other scheduling limits and status propagation are preserved
