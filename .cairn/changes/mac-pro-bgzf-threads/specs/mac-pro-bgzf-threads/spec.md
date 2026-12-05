## MODIFIED Requirements

### Requirement: Indexed BGZF streams

r[onix.britton-mac-pro.bgzf-streams] The Mac Pro MUST expose a qualified argument file for packing a single regular file as a BGZF stream at level 3 with 24 bgzip workers, the library slices and mixed records qualifying with byte-identical archives and indexes, and index-based byte-range reads staying correct. It MUST keep the existing requests and leave stock tools unchanged.

#### Scenario: Pack and index one archive

- **GIVEN** a quiescent regular file and a fresh output path
- **WHEN** the operator uses the installed argument file with `mac-pro-bgzip`
- **THEN** the archive and index appear byte-identically at the qualified
  24-worker savings
