# Britton-desktop Dictation Specification Delta

## REMOVED Requirements

### Requirement: Britton-desktop has offline session dictation without raw keyboard access
r[onix.britton_desktop.earwig.session] britton-desktop MUST install Earwig from the locked upstream module, with its upstream default speech model, and start the upstream daemon with the graphical session. It MUST disable Earwig's keyboard udev rule and its own hotkey registration, as on aspen3. The shared Niri keymap MUST bind Super+Ctrl+Space to `earwig toggle` and Super+Ctrl+Escape to `earwig cancel` on this host, and keep Super+Space for the launcher.

Removal rationale: britton-desktop is a headless server with no graphical session; `onix.headless_desktop.tags` replaces it. Dictation remains on aspen3 under `onix.aspen3.earwig.session`.
