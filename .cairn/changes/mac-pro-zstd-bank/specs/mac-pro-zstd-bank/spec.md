## MODIFIED Requirements

### Requirement: Banked Zstandard streams

r[onix.britton-mac-pro.zstd-streams] The Mac Pro MUST expose `mac-pro-zstd` with pack and restore subcommands that produce independent Zstandard frames with the existing worker counts and compression level, pinned by default to CPUs 4–11 and selectable to CPUs 16–23 with `--bank 1`. Arbitrary `--bank` values and missing arguments MUST exit 64. The preset MUST keep stock `zstd`/pzstd, archive compatibility and byte-identical output, and meet the measured elapsed and CPU bounds.

#### Scenario: Pack a large archive without leaving the performance bank

- **GIVEN** a large regular file on standard input and a new output stream
- **WHEN** the operator runs the pack subcommand, optionally with `--bank 1`
- **THEN** the same independent-frame archive is produced on the selected bank at the qualified speedup
