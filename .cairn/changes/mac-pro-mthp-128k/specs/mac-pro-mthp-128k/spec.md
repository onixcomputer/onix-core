## ADDED Requirements

### Requirement: Restore the qualified policy after the folio trial

r[onix.britton-mac-pro.mthp-128k] The Mac Pro MUST withdraw the trial service after the reproducibility gate fails. The active system MUST retain the prior `never` policy for 128 KiB anonymous folios and leave the other page-size policies unchanged.

#### Scenario: Complete a rejected live trial

- **GIVEN** a candidate that does not consistently meet the full-workload timing gate
- **WHEN** the known-good closure is restored from main through Clan
- **THEN** the trial unit is absent, the pretrial policy is restored, and the existing boot and management paths still work
