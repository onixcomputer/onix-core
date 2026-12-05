## MODIFIED Requirements

### Requirement: Accelerated PAR2 recovery

r[onix.britton-mac-pro.par2] The Mac Pro MUST expose an opt-in PAR2 preset that runs par2cmdline-turbo pinned to CPUs 4–11 with `--bank 1` selecting 16–23, inside a 1024 uclamp floor. It SHOULD use four processing threads for create invocations at numeric redundancy of 10% or less (including the 5% default) while leaving heavy, verify and repair invocations and explicit `-t`/`-T` requests on the tool's automatic thread count. It MUST pass every operand through unchanged, keep recovery output identical, and refuse unknown banks or missing arguments.

#### Scenario: Create default 5% parity

- **GIVEN** a readable file set
- **WHEN** the operator runs `mac-pro-par2 create -r5 out.par2 FILES...`
- **THEN** the recovery files appear byte-identically at the clamped four-thread savings
