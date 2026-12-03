## ADDED Requirements

### Requirement: Use the qualified Mac Pro native build worker count

r[onix.britton-mac-pro.native-build-fanout] The Mac Pro MUST default to four workers per Nix build and keep the six-job limit, existing CPU weight and I/O policy.

#### Scenario: Six parallel native derivations

- **GIVEN** six local builds honor `NIX_BUILD_CORES` and run through the system daemon
- **WHEN** the system-default arm uses four workers per build without a client override
- **THEN** builds produce the same objects and satisfy the qualified build and foreground performance margins
