## MODIFIED Requirements

### Requirement: Desktop tags preserve supported quiet boot settings

r[onix.clan_deploy.initrd.quiet] The greeter tag MUST use Bootvine for boot/shutdown progress, preserve visibility of early kernel errors, and avoid Plymouth-specific splash/status settings. The unused COSMIC tag MUST retain its existing Plymouth presentation. Neither tag may define the removed `boot.initrd.verbose` option.

#### Scenario: Greeter startup uses a live progress display

r[onix.clan_deploy.initrd.quiet.parameters]
- GIVEN the greeter tag is evaluated
- WHEN its boot settings are inspected
- THEN Bootvine is enabled, Plymouth is not enabled by that tag, and early kernel errors remain visible at console log level 3
- AND the tag does not add `splash` or `rd.systemd.show_status=false`

#### Scenario: COSMIC remains unchanged

- GIVEN the unused COSMIC desktop tag is evaluated
- WHEN its boot settings are inspected
- THEN Plymouth and the tag's existing quiet kernel parameters remain unchanged
