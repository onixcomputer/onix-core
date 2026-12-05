## MODIFIED Requirements

### Requirement: Explicit-file literal search

r[onix.britton-mac-pro.bulk-grep] The Mac Pro MUST expose an explicit-file literal search that runs ripgrep with a selectable performance CPU set: three threads on CPUs 4-11 by default, three threads on CPUs 16-23 through `--bank 1`, or sixteen threads across both performance clusters through `--bank wide`. It MUST emit the same NUL-separated matched-path set for the same literal and files, refuse unusable operands, and leave stock tools unchanged.

#### Scenario: Search a large explicit file set

- **GIVEN** a literal and readable regular files
- **WHEN** the operator runs the search with `--bank wide`
- **THEN** the same matched paths appear at the qualified wide-mode savings
