## ADDED Requirements

### Requirement: The fast artifact writer keeps ZIP compatibility

r[onix.britton-mac-pro.zip-artifact-fast] The Mac Pro `mac-pro-zip-artifact` launcher MUST pack one regular file as a standard single-member Deflate ZIP with the zlib-ng pigz writer and the `-K -6 -p 2 -c` arguments. It MUST produce a valid member whose decompressed digest matches the input, no more than 1.2% larger than the installed distribution-pigz preset, and at most 0.75x its wall time on both a 512 MiB text and a 512 MiB mixed fixture.

#### Scenario: Pack one artifact

- **GIVEN** a quiescent regular file and the installed pigz preset as the baseline
- **WHEN** the operator runs the launcher
- **THEN** the ZIP member validates, its digest matches, its size is within 1.2%,
  and the wall time is at most 0.75x
