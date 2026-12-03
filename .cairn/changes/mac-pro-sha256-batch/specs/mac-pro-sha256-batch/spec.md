## ADDED Requirements

### Requirement: Generate standard SHA-256 manifests using a bounded file pool

r[onix.britton-mac-pro.sha256-batch] The Mac Pro MUST expose an opt-in command that hashes independent regular files with up to four native workers and emits the stock SHA-256 manifest in argument order.

#### Scenario: Hash an artifact batch for stock verification

- **GIVEN** multiple readable local files, including paths with spaces or escapes
- **WHEN** an operator invokes `mac-pro-sha256sum` with those paths
- **THEN** its output matches serial `sha256sum` byte-for-byte, is verifiable by the stock checker, and meets the measured batch gates

#### Scenario: One file cannot be opened

- **GIVEN** a requested file is missing or unreadable
- **WHEN** the operator attempts to generate a manifest
- **THEN** the command returns a failure without printing a partial manifest
