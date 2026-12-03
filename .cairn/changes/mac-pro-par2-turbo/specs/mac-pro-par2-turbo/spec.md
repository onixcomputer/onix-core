## ADDED Requirements

### Requirement: Accelerated standard PAR2 recovery sets on the Mac Pro

r[onix.britton-mac-pro.par2-turbo] The Mac Pro MUST provide the locked AArch64 PAR2 Turbo toolkit without replacing existing commands or policies. In the documented two-worker budget, parity creation MUST meet the elapsed, CPU, memory and volume size gates, and recovery volumes MUST interoperate with stock PAR2.

#### Scenario: Recover a partly damaged archive

- **GIVEN** deterministic source files and standard PAR2 recovery volumes made by either the Mac toolkit or stock PAR2
- **WHEN** the other implementation verifies and repairs damage within the recovery budget
- **THEN** verification detects the damage and repair restores every original byte
