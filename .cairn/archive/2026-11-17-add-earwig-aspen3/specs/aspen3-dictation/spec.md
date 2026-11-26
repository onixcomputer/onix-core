## ADDED Requirements

### Requirement: Earwig uses the locked upstream integration

r[onix.aspen3.earwig.source] Earwig MUST use the locked `adeci/earwig` flake's NixOS module and package, MUST reuse the repository nixpkgs and treefmt-nix inputs, and adding it MUST NOT update existing input revisions.

#### Scenario: Upstream integration is added

- GIVEN the repository's existing locked dependencies
- WHEN the Earwig integration is evaluated
- THEN the upstream module and package use the new locked source
- AND pre-existing input revisions remain unchanged

### Requirement: Aspen3 has offline session dictation without raw keyboard access

r[onix.aspen3.earwig.session] Aspen3 MUST install Earwig and its upstream default speech model and start the upstream daemon with the graphical session. This integration MUST disable Earwig's raw keyboard permission rules and hotkey registration and MUST NOT enable the service on other machines.

#### Scenario: Aspen3 is evaluated

- GIVEN aspen3's Niri desktop and audio server
- WHEN its NixOS configuration evaluates
- THEN the Earwig package and pinned default model are installed
- AND the user daemon starts and stops with `graphical-session.target`
- AND Earwig does not add keyboard-reading permissions or register its own hotkey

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
