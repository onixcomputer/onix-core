## Why

Britton asked to add earwig next, after its aspen3 integration. He chose britton-desktop, set up like aspen3, and asked for earwig to start in aspen3's running session instead of waiting for the next login.

## What Changes

- Import the locked upstream `earwig` NixOS module on britton-desktop and enable it with aspen3's settings:
  - no keyboard udev rule (`keyboardAccess = false`);
  - no hotkey of its own (`settings.hotkey.key = ""`, `portal = false`);
  - the upstream default offline model.
- britton-desktop uses the shared Noctalia Niri profile, which renders Super+Ctrl+Space (`earwig toggle`) and Super+Ctrl+Escape (`earwig cancel`) on any host that enables earwig. Nothing in the keymap changes.
- Narrow aspen3's exclusivity clause so that hosts with their own dictation requirement may enable earwig.
- After deploying, start the earwig user service in britton-desktop's running session. Also start it in aspen3's, where it was installed by the 2026-11-18 deploys but had not started.

## Impact

- Files: `machines/britton-desktop/configuration.nix`.
- britton-desktop gains the earwig package, its 0.6B default model and a user service. On Linux, earwig keeps the microphone stream open while the daemon runs (`audio.keep_open` defaults to true), as on aspen3.
- On both hosts `brittonr` is in the `input` group, so the daemon can open the keyboards even without earwig's udev rule. With no hotkey set, it acts only on `earwig toggle` and `earwig cancel` from Niri.
- Other hosts are unchanged.
