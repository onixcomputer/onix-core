# Britton-desktop Dictation Specification

## Purpose

Provide local offline dictation in britton-desktop's Niri desktop, set up like aspen3's, without granting Earwig its own keyboard permission or hotkey.

## Requirements

### Requirement: Britton-desktop has offline session dictation without raw keyboard access

r[onix.britton_desktop.earwig.session] britton-desktop MUST install Earwig from the locked upstream module, with its upstream default speech model, and start the upstream daemon with the graphical session. It MUST disable Earwig's keyboard udev rule and its own hotkey registration, as on aspen3. The shared Niri keymap MUST bind Super+Ctrl+Space to `earwig toggle` and Super+Ctrl+Escape to `earwig cancel` on this host, and keep Super+Space for the launcher.

#### Scenario: britton-desktop is evaluated

- GIVEN britton-desktop's Niri desktop and audio server
- WHEN its NixOS configuration evaluates
- THEN the Earwig package and pinned default model are installed
- AND the user daemon starts and stops with `graphical-session.target`
- AND Earwig adds no keyboard udev rule and registers no hotkey of its own
- AND the generated Niri configuration binds both dictation chords and still binds Super+Space to the launcher

#### Scenario: britton-desktop is deployed

- GIVEN britton-desktop switched to the configuration with Earwig
- WHEN the daemon runs in Britton's session
- THEN it has loaded the default model on a compute backend
- AND it answers `earwig status` on its session socket
