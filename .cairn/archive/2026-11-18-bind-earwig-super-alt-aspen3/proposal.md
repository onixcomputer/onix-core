## Why

Britton wants to start dictation on aspen3 from the keyboard without the three-key Super+Ctrl+Space chord. He first asked for Left Alt, then settled on Super+Alt. He also chose earwig's hold-or-toggle mode and watch-only keyboard handling, and wants this on aspen3 only.

## What Changes

- On aspen3, set earwig's own hotkey to `Super+Alt`, held with no other key:
  - holding it records until release;
  - a quick tap records until the next press;
  - a third key while both are down discards the recording.
- Keep `keyboardAccess = false` and `portal = false`, and set `block = false`. earwig watches the keyboards it can already read through `brittonr`'s `input` group and never grabs them, so niri and applications still see Super and Alt.
- Keep Niri's Super+Ctrl+Space and Super+Ctrl+Escape bindings.

## Impact

- Files: `machines/aspen3/configuration.nix`.
- aspen3's earwig daemon restarts once to read the new `/etc/xdg/earwig/config.toml`.
- Every Super+Alt shortcut starts dictation for a moment and then discards it. The shared Niri keymap has no Mod+Alt bindings.
- britton-desktop keeps earwig without its own hotkey.
