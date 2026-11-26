# Aspen3 Dictation Specification

## Purpose

Provide local offline dictation in aspen3's Niri desktop without granting applications raw keyboard-reading permissions.

## Requirements

### Requirement: Earwig uses the locked upstream integration

r[onix.aspen3.earwig.source] Earwig MUST use the locked `adeci/earwig` flake's NixOS module and package, MUST reuse the repository nixpkgs and treefmt-nix inputs, and adding it MUST NOT update existing input revisions.

#### Scenario: Upstream integration is added

- GIVEN the repository's existing locked dependencies
- WHEN the Earwig integration is evaluated
- THEN the upstream module and package use the new locked source
- AND pre-existing input revisions remain unchanged

### Requirement: Aspen3 has offline session dictation without raw keyboard access

r[onix.aspen3.earwig.session] Aspen3 MUST install Earwig and its upstream default speech model and start the upstream daemon with the graphical session. This integration MUST NOT add Earwig's keyboard udev rule or register with the GlobalShortcuts portal. Machines without their own dictation requirement MUST NOT enable the service.

#### Scenario: Aspen3 is evaluated

- GIVEN aspen3's Niri desktop and audio server
- WHEN its NixOS configuration evaluates
- THEN the Earwig package and pinned default model are installed
- AND the user daemon starts and stops with `graphical-session.target`
- AND Earwig adds no keyboard udev rule and does not use the GlobalShortcuts portal

### Requirement: Niri owns the Aspen3 dictation shortcuts

r[onix.aspen3.earwig.shortcuts] The existing typed keymap MUST define Super+Ctrl+Space to toggle Earwig and Super+Ctrl+Escape to cancel. Niri MUST render those commands using the configured package only when the host enables Earwig, preserve the existing Super+Space launcher, and leave other hosts' bindings unchanged.

#### Scenario: Enabled host renders its bindings

- GIVEN aspen3 enables Earwig
- WHEN its managed Niri configuration is generated
- THEN Super+Ctrl+Space invokes the configured Earwig executable with `toggle`
- AND Super+Ctrl+Escape invokes it with `cancel`
- AND Super+Space still invokes the Noctalia launcher
- AND dictation bindings are not active while the screen is locked

#### Scenario: Another host renders its bindings

- GIVEN a Niri host does not enable Earwig
- WHEN its managed Niri configuration is generated
- THEN neither Earwig command is rendered
- AND its pre-existing shortcuts remain unchanged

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
