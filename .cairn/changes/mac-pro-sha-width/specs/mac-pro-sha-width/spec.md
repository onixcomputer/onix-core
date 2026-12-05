## MODIFIED Requirements

### Requirement: Parallel SHA-256 batch

r[onix.britton-mac-pro.sha256-batch] The Mac Pro MUST expose an opt-in batch that hashes a readable file list with a bounded worker pool while preserving argument order, and publish only after every checksum succeeds. It MUST default to 32 workers and MUST accept `--jobs 1..32`. It MUST produce byte-identical manifests to the eight-worker shape for the same inputs, refuse unknown flags, invalid counts and unreadable files, and leave stock `sha256sum` unchanged.

#### Scenario: Hash a large sweep

- **GIVEN** a list of readable regular files
- **WHEN** the operator runs `mac-pro-sha256sum FILES...`
- **THEN** the stock manifest appears in argument order at the qualified
  32-worker savings
