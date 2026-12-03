## ADDED Requirements

### Requirement: Allocate a physical decoder per managed preview

r[onix.britton-mac-pro.avd-allocation] The Mac Pro MUST expose an opt-in, operator-only launcher that puts at most one managed FFmpeg job in each existing AVD slice. It MUST reject a third job with exit 75, return an admitted job's status, and use the existing VA-API preview binary without changing default placement, device permissions, or driver configuration. Managed jobs MUST run as non-root with a private network and no home access.

#### Scenario: Two concurrent previews

- **GIVEN** both managed decoder slots are idle
- **WHEN** two supported previews start through the launcher
- **THEN** each uses a distinct physical Apple decoder and delivers the same decoded output as its unrestricted counterpart

#### Scenario: All decoder slots are occupied

- **GIVEN** both managed slots already have running previews
- **WHEN** an operator calls the launcher while both slots remain occupied
- **THEN** it returns 75 without starting another preview
