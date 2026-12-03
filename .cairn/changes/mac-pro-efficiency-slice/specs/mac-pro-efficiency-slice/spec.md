## ADDED Requirements

### Requirement: Place opt-in background jobs on the Mac Pro efficiency cores

r[onix.britton-mac-pro.efficiency-slice] The Mac Pro MUST provide `macprobackground.slice` for opt-in work on its eight Blizzard cores. The slice MUST NOT move existing jobs or alter the default CPU mask or governor.

#### Scenario: Run background work alongside a foreground encode

- **GIVEN** a running J180d generation and a foreground encoder in its default slice
- **WHEN** the operator starts a background job in `macprobackground.slice`
- **THEN** the background job and its descendants can run only on CPUs 0–3 and 12–15
- **AND** the foreground encoder retains its unrestricted CPU mask and produces the same output
