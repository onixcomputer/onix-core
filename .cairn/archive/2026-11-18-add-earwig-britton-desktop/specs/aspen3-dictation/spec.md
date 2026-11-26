## MODIFIED Requirements

### Requirement: Aspen3 has offline session dictation without raw keyboard access

r[onix.aspen3.earwig.session] Aspen3 MUST install Earwig and its upstream default speech model and start the upstream daemon with the graphical session. This integration MUST disable Earwig's raw keyboard permission rules and hotkey registration. Machines without their own dictation requirement MUST NOT enable the service.

#### Scenario: Aspen3 is evaluated

- GIVEN aspen3's Niri desktop and audio server
- WHEN its NixOS configuration evaluates
- THEN the Earwig package and pinned default model are installed
- AND the user daemon starts and stops with `graphical-session.target`
- AND Earwig does not add keyboard-reading permissions or register its own hotkey
