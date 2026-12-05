## ADDED Requirements

### Requirement: Unpinned SHA-256 batch

r[onix.britton-mac-pro.sha-batch] The Mac Pro MUST keep `mac-pro-sha256sum [--] FILE...` as a four-worker batch with no bank selection, preserving argument order, NUL-ordered manifest lines and fail-closed behavior. Scripts MUST drop the withdrawn `--bank` option.

#### Scenario: Hash a batch after the withdrawal

- **GIVEN** one or more regular files
- **WHEN** the operator runs the preset without a bank selector
- **THEN** the previously qualified manifest is produced with workers left to the scheduler

## REMOVED Requirements

### Requirement: Banked SHA-256 batch

r[onix.britton-mac-pro.sha-bank] The Mac Pro MUST no longer expose the `--bank` selector on `mac-pro-sha256sum`; live requalification showed no difference from the unpinned four-worker batch. **Migration:** drop the `--bank` option; `mac-pro-sha256sum [--] FILE...` remains the supported form.
