## Context

`add-earwig-aspen3` (archived 2026-11-17) pinned the `adeci/earwig` flake, enabled its NixOS module on aspen3, and added the dictation chords to the shared typed Niri keymap. The binding group renders only when the owning NixOS host enables earwig. britton-desktop runs Niri through the same Noctalia Home Manager profile, and its Home Manager activation succeeds again. It has no NVIDIA GPU. Its AMD Granite Ridge iGPU drives the display, and earwig transcribes through Vulkan when a device is present, otherwise on the CPU.

On aspen3 the daemon was installed by today's deploys but had not started: switching does not start a new user service in a session that is already running.

## Decisions

1. Reuse aspen3's settings unchanged:
   - `keyboardAccess = false`;
   - an empty `settings.hotkey.key` and `portal = false`, so Niri owns the chords and earwig registers nothing;
   - the module's default model, history and appearance.

   Inserting text uses Niri's input-method and virtual-keyboard protocols.
2. Record britton-desktop's requirement in its own capability, `britton-desktop-dictation`, and narrow aspen3's "MUST NOT enable the service on other machines" clause. It now names hosts without their own dictation requirement, rather than renaming the aspen3 capability and its code references.
3. `keyboardAccess = false` only omits earwig's udev rule. `brittonr` already reads keyboards through the `input` group on both hosts, so the daemon opens them anyway. With no key set it reports "no key set" and takes its commands from the socket that Niri's bindings use. This is recorded, not changed: removing the group would break the input tools that need it.
4. Start the user service in the running sessions after deploying, as Britton asked. Otherwise it would start at the next login.

## Verification Plan

- Evaluate and build britton-desktop: the earwig package and model, the user unit, no earwig udev rule, `/etc/xdg/earwig/config.toml`, and the Niri bindings rendered for this host next to the Super+Space launcher.
- After deploying, check:
  - the daemon is active in britton-desktop's session, loaded the default model, and names its compute backend;
  - `earwig status` answers over the session socket;
  - aspen3's daemon is active with its model loaded.
- Live microphone dictation needs Britton at the machine and is not exercised here.
- Run Cairn gates and validation, merge the requirements and archive.
