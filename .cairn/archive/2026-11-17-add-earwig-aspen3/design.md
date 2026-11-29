## Context

Aspen3 runs Niri through the shared Noctalia Home Manager profile. Its typed Nickel keymap reserves Mod+Space for the launcher. Earwig's upstream module defaults to Super+Space and seat-wide raw keyboard access, so enabling those defaults would conflict with the launcher and allow other applications of the active user to read keyboard input.

## Decisions

1. Consume the pinned upstream flake and NixOS module rather than copying packaging or writing a duplicate daemon. Follow the root nixpkgs and treefmt-nix inputs. Keep all existing lock nodes unchanged.
2. Enable the module only in `machines/aspen3/configuration.nix`. Retain the default model installed by the module so dictation is available offline after installation. Let the upstream module own session startup, restart policy, and model discovery.
3. Set `keyboardAccess = false`, an empty hotkey key, and `hotkey.portal = false`. Niri invokes `earwig toggle` and `earwig cancel`; it inserts through the existing Wayland protocols without granting raw input access.
4. Define the two shortcut keys in the existing shared typed keymap and the command records in the existing typed Niri binding file. Render that binding group only when the owning NixOS host enables Earwig, using the exact configured package path. Other machines retain their current bindings and package closures.
5. Preserve the launcher and lock-screen chords. Do not add allow-when-locked bindings or change microphone, model, history, or appearance preferences.
6. This is a repository configuration request, not authorization to deploy or record audio on aspen3.

## Verification Plan

- Evaluate the actual Aspen3 service, model identity, systemd user lifecycle, package inclusion, hotkey settings, and rendered Niri activation artifact.
- Validate the generated Niri config with the pinned compositor; verify the new commands and existing launcher coexist, and another Niri host has no Earwig commands.
- Realize the Earwig package and default model and exercise the CLI without starting a live recording, recording exact environmental blockers if realization is unavailable.
- Run Cairn proposal/design/tasks gates and canonical validation with the local policy, and retain observed evidence before closeout.
