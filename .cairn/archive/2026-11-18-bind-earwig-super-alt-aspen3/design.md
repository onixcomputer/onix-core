## Context

aspen3 runs earwig with no hotkey of its own; Niri binds Super+Ctrl+Space to `earwig toggle`. Niri cannot bind modifiers alone, and it has no release events, so it cannot express a held two-modifier chord. earwig can: its hotkey accepts modifiers alone, such as `Super+Alt`. The daemon already reads aspen3's keyboards, because `brittonr` is in the `input` group. Its matcher fires when the trigger goes down with exactly the other modifier held, and reports a chord when any further key goes down; the session discards the recording on that chord.

## Decisions

1. Use earwig's own hotkey with `key = "Super+Alt"` and `mode = "hold-or-toggle"`. This is earwig's default mode, set explicitly so it is locked and visible in the configuration.
2. Set `block = false` and leave `keyboardAccess = false`. Blocking a hotkey that contains Alt or Super needs a keyboard grab plus a uinput clone that re-emits every key. That would put earwig in the path of all typing, and it would need the uaccess udev rule. Watching only keeps Niri and applications receiving both keys.
3. Keep the Niri chords. They give a hands-free toggle and a cancel.
4. Leave britton-desktop unchanged, as Britton chose.

## Verification Plan

- Build aspen3 and check that the rendered `/etc/xdg/earwig/config.toml` has `key = "Super+Alt"`, `mode = "hold-or-toggle"`, `block = false` and `portal = false`.
- Deploy aspen3 and restart earwig in Britton's session. Check that `earwig status` reports the keyboard as the hotkey source with key `Super+Alt`, watching but not blocking, and that the daemon has no keyboard grab.
- Live dictation needs Britton at aspen3.
