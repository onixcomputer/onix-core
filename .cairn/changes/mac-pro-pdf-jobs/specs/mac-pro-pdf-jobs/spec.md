## ADDED Requirements

### Requirement: The PDF launcher keeps every performance core busy

The Mac Pro `mac-pro-pdf-png` launcher SHALL default to 16 concurrent page jobs,
accept `--jobs` from 1 through 16, and SHALL emit byte-identical page PNGs for a
given PDF at any accepted job count.

#### Scenario: Sixteen-page fixture
- **WHEN** a 16-page image PDF is rendered without `--jobs`
- **THEN** it matches the installed 8-job default's page PNG bytes and is at most
  0.75x its wall time
