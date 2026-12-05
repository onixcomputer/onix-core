## ADDED Requirements

### Requirement: The PDF launcher keeps every performance core busy

r[onix.britton-mac-pro.pdf-jobs] The Mac Pro `mac-pro-pdf-png` launcher MUST default to 16 concurrent page jobs, accept `--jobs` from 1 through 16, and MUST emit byte-identical page PNGs for a given PDF at any accepted job count.

#### Scenario: Sixteen-page fixture

- **GIVEN** a 16-page image PDF rendered by the installed 8-job default
- **WHEN** the operator renders it without `--jobs`
- **THEN** the page PNG bytes match and the wall time is at most 0.75x
