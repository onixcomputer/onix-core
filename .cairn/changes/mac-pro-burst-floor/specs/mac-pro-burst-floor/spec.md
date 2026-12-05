## MODIFIED Requirements

### Requirement: Mac Pro burst CPU boost

r[onix.britton-mac-pro.burst-boost] The Mac Pro MUST expose an opt-in wrapper that raises a short command's uclamp utilization floor so the scheduler keeps performance cores at high frequency for the job's duration. It MUST use a floor of 1024, pass argv literally, preserve exit status and affinity, refuse missing operands, and leave the background wrapper and banked launchers unchanged.

#### Scenario: Run a short latency-sensitive burst

- **GIVEN** a short command and its arguments
- **WHEN** the operator runs `mac-pro-burst-run COMMAND ARGS...`
- **THEN** the command runs with the qualified burst floor and its exit status is returned
