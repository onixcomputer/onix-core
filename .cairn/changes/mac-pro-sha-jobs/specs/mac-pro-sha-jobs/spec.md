## MODIFIED Requirements

### Requirement: Mac Pro SHA-256 batch

r[onix.britton-mac-pro.sha256-batch] The Mac Pro MUST expose an opt-in batch that hashes a readable file list with a bounded worker pool while preserving argument order, and publish only after every checksum succeeds. It MUST default to four workers and MUST accept `--jobs 1..8`. It MUST produce byte-identical manifests to the default shape for the same inputs, refuse unknown flags, invalid counts and unreadable files, and leave stock `sha256sum` unchanged.

#### Scenario: Hash a large set quickly

- **GIVEN** a readable file list
- **WHEN** the operator runs `mac-pro-sha256sum --jobs 8 FILES...`
- **THEN** the same ordered manifest appears at the qualified eight-worker savings
