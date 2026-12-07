# Tasks: aspen3 daily driver & Noctalia v5 fleet cockpit

- [x] Make `onix.idle.suspend` battery-aware (`onBatteryOnly = true`) in `inventory/home-profiles/brittonr/noctalia/idle.nix` and enable it on `machines/aspen3/configuration.nix`
- [x] Add AC/USB4-dock automatic `power-profiles-daemon` switching in `machines/aspen3/power-profile.nix`
- [x] Add detachable keyboard cover (`0b05:1a30`) tablet-mode tracking and `wvkbd` OSK toggle in `machines/aspen3/tablet-mode.nix` and `inventory/home-profiles/brittonr/noctalia/osk.nix`
- [x] Add evaluation-time switch-isolation assertions to `machines/aspen3/optional-usb-nvme.nix`
- [x] Migrate Noctalia bar and plugin configuration to v5 schema and enable `programs.noctalia.checkConfig = true`
- [x] Implement the `brittonr/fleet-cockpit` Noctalia v5 Luau plugin and bounded `fleet-cockpit-status` helper
- [x] Add `onix-jump` (`Mod+Slash`) and `onix-voice-capture` (`Mod+C` / `Mod+Shift+C`) in `cockpit.nix` and `lib/niri-keybinds.ncl`
- [x] Verify `nix eval` on `aspen3` and `britton-desktop` plus `niri-config-validate` and `aspen3-input-palm-rejection`
