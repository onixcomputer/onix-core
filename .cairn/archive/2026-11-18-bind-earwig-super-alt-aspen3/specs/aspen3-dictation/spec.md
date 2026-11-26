## MODIFIED Requirements

### Requirement: Aspen3 has offline session dictation without raw keyboard access

r[onix.aspen3.earwig.session] Aspen3 MUST install Earwig and its upstream default speech model and start the upstream daemon with the graphical session. This integration MUST NOT add Earwig's keyboard udev rule or register with the GlobalShortcuts portal. Machines without their own dictation requirement MUST NOT enable the service.

#### Scenario: Aspen3 is evaluated

- GIVEN aspen3's Niri desktop and audio server
- WHEN its NixOS configuration evaluates
- THEN the Earwig package and pinned default model are installed
- AND the user daemon starts and stops with `graphical-session.target`
- AND Earwig adds no keyboard udev rule and does not use the GlobalShortcuts portal

## ADDED Requirements

### Requirement: Super+Alt drives dictation on aspen3

r[onix.aspen3.earwig.super_alt] On aspen3, Earwig MUST watch Super+Alt, with no other key, as its own hotkey in hold-or-toggle mode. Holding it records until release, and a quick tap records until the next press. A further key pressed while both are held MUST discard the recording. Earwig MUST NOT grab keyboards there, so Niri and applications keep receiving Super and Alt. Niri's Super+Ctrl+Space and Super+Ctrl+Escape bindings MUST keep working.

#### Scenario: Aspen3's hotkey configuration is rendered

- GIVEN aspen3's configuration
- WHEN `/etc/xdg/earwig/config.toml` is generated
- THEN it sets the hotkey key `Super+Alt`, mode `hold-or-toggle`, `block = false` and `portal = false`

#### Scenario: The running daemon watches Super+Alt

- GIVEN aspen3 switched and Earwig restarted in Britton's session
- WHEN `earwig status` is asked
- THEN the hotkey source is the keyboard with key `Super+Alt`
- AND it is watching without blocking
