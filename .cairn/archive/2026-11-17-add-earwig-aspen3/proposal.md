## Why

Aspen3 needs local speech dictation in its Niri desktop. Earwig provides a NixOS module, session-scoped daemon, Vulkan/CPU transcription, and a pinned offline model.

## What Changes

- Add the upstream `adeci/earwig` flake, reusing the repository nixpkgs and treefmt-nix inputs without updating existing dependencies.
- Import and enable its NixOS module only on aspen3, retaining the upstream package, default speech model, and graphical-session lifecycle.
- Disable upstream raw keyboard access and hotkey registration. Add Niri-owned toggle/cancel shortcuts only when the host enables Earwig, preserving Super+Space for the launcher.
- Keep model, microphone, and appearance choices user-configurable except for compositor-owned hotkey registration.

## Impact

- Files: `flake.nix`, `flake.lock`, `machines/aspen3/configuration.nix`, and the existing typed Niri keymap/rendering files.
- Shortcuts: Super+Ctrl+Space toggles dictation; Super+Ctrl+Escape cancels it. No keyboard-reading permission is added for arbitrary user applications.
- Verification: evaluate Aspen3's real module and rendered Niri configuration, validate the compositor configuration, realize the package/model where available, and run native Cairn gates and validation.
- Scope: configuration only; no production deployment, microphone recording, or change to other hosts' shortcuts.
