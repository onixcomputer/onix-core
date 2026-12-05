## ADDED Requirements

### Requirement: The PDF launcher uses the whole machine on long documents

r[onix.britton-mac-pro.pdf-jobs-32] The Mac Pro `mac-pro-pdf-png` launcher MUST default to 32 concurrent page jobs, accept `--jobs` from 1 through 64, and MUST emit byte-identical page PNGs for a given PDF at any accepted job count.

#### Scenario: Forty-eight-page fixture

- **GIVEN** a 48-page 1200x1600 image PDF rendered by the installed 16-job default
- **WHEN** the operator renders it without `--jobs`
- **THEN** the page PNG bytes match and the wall time is at most 0.95x, with
  peak page-buffer memory documented in the change
