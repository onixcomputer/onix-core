## ADDED Requirements

### Requirement: Opt-in parallel regular-file manifests

r[onix.britton-mac-pro.parallel-find] The Mac Pro MUST expose an opt-in four-worker GNU find launcher for stable readable directory trees. It MUST produce the same set of NUL-delimited regular-file paths as a stock same-filesystem walk, reject traversal errors without emitting a manifest, and meet the qualified resource and elapsed bounds without changing defaults.

#### Scenario: Produce a manifest for a large local workspace

- **GIVEN** a canonical absolute directory and scratch space outside that tree
- **WHEN** the operator runs the launcher
- **THEN** the launcher emits every regular file once per path without following symlinks or descending into another filesystem
