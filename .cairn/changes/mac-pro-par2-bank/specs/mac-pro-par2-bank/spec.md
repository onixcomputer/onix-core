## ADDED Requirements

### Requirement: Banked par2 runner

r[onix.britton-mac-pro.par2-bank] The Mac Pro MUST expose an opt-in `mac-pro-par2` wrapper that forwards par2 arguments to `par2cmdline-turbo` pinned by default to CPUs 4–11, selectable to 16–23 with `--bank 1`. It MUST produce byte-identical PAR2 output, keep creation wall time within the qualified bound, cut median CPU, reject unknown banks and missing arguments with status 64, and leave stock par2 unchanged.

#### Scenario: Create parity with less CPU

- **GIVEN** a data file and par2 create arguments
- **WHEN** the operator runs the wrapper with an optional bank selector
- **THEN** the same PAR2 set is produced on the selected bank with the qualified CPU savings
