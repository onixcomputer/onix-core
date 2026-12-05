## MODIFIED Requirements

### Requirement: The fast artifact writer keeps ZIP compatibility

r[onix.britton-mac-pro.zip-artifact-fast] The Mac Pro `mac-pro-zip-artifact` launcher MUST pack one regular file as a standard single-member Deflate ZIP with the zlib-ng pigz writer, `-K -6 -c`, and sixteen pigz processes. It MUST produce a valid member whose decompressed digest matches the input, no more than 1.2% larger than the two-process preset, and at most 0.5x its wall time on a 512 MiB text fixture.

#### Scenario: Pack one artifact

- **GIVEN** a quiescent regular file and the two-process preset as the baseline
- **WHEN** the operator runs the launcher
- **THEN** the ZIP member validates, its digest matches, its size is within 1.2%,
  and the wall time is at most 0.5x
