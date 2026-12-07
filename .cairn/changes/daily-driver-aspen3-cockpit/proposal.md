# Proposal: Make aspen3 the portable daily driver with a fleet cockpit

## Why

aspen3 (ASUS ROG Flow Z13 GZ302EAC, Strix Halo convertible) is now the primary daily driver, and britton-desktop is the headless server. aspen3 still carries server-era choices: idle suspend is disabled outright, the power profile never follows the adapter or the USB4 eGPU dock, and detaching the keyboard cover leaves no way to type.

The Noctalia desktop runs v5.4.1, which uses Luau plugins and a TOML schema. The repository still writes v4-shaped bar settings and installs v4 QML plugins into a directory v5 never reads, so the declared bar and plugins have no effect. Fleet attention (failed units, disk headroom, ssh-clipboard, open Kiln decisions) has no place in the shell, and switching between windows, Rex/Herdr sessions, repositories and Kiln needs several tools.

## What Changes

- Suspend aspen3 after the idle timeout only on battery; on mains or USB-C power it dims and powers off the displays and stays reachable. r[onix.aspen3.power.idle] r[onix.aspen3.power.idle.battery_only]
- Switch the power-profiles-daemon profile from the power source and USB4 dock state on every adapter or dock transition. r[onix.aspen3.power.profile]
- Track the detachable keyboard cover (USB `0b05:1a30`) and run a hidden wvkbd on-screen keyboard with a bar toggle while it is detached. r[onix.aspen3.tablet_mode]
- Assert at evaluation time that nothing outside the opt-in external-NVMe group pulls its units in, so an absent disk cannot fail boot or `switch-to-configuration`. r[onix.aspen3.nvme.switch_clean]
- Move the Noctalia bar and plugin tables to the v5 schema, load plugins from immutable store-path sources, and enable build-time config validation. r[onix.noctalia.v5_bar] r[onix.noctalia.plugins] r[onix.noctalia.config_check]
- Add the `brittonr/fleet-cockpit` bar plugin and its bounded `fleet-cockpit-status` helper. r[onix.noctalia.fleet_cockpit]
- Add `onix-jump` (Mod+Slash) over Niri windows, Rex and Herdr sessions, `~/git` repositories and Kiln, and `onix-voice-capture` (Mod+C, Mod+Shift+C) that routes an Earwig transcript or typed note to the clipboard, Mneme or the swarm. r[onix.noctalia.jump] r[onix.noctalia.capture]

## Impact

- **Files**: `machines/aspen3/{configuration,power-profile,tablet-mode,optional-usb-nvme}.nix`; `inventory/home-profiles/brittonr/noctalia/` (`idle.nix`, `osk.nix`, `cockpit.nix`, `cockpit/`, `plugins.nix`, `plugins/fleet-cockpit/`, `noctalia-config.nix`, `noctalia-sections/{bar,extras}.nix`, `lib/niri-keybinds.{ncl,nix}`).
- **Hosts**: the Noctalia profile changes reach every `hm-laptop` host (britton-fw, bonsai, aspen3) and britton-desktop. Only aspen3 enables battery-only suspend, power-profile switching, tablet mode and the on-screen keyboard.
- **Risk**: The new `bar.main` replaces the accidental v4 `widgets` bar; Settings overrides saved for `bar.widgets` in the state-dir `settings.toml` no longer apply. A hand-picked power profile holds only until the next adapter or dock transition. Battery suspend pauses aspen3's Slurm worker and remote inference while it sleeps.
- **Non-goals**: Removing aspen3 from the Slurm cluster (`modules/slurm/lib.nix` lists it), migrating the other Noctalia sections to v5, and changing Kiln, Mneme or Earwig.
- **Testing**: aspen3 and britton-desktop toplevels evaluate; the generated Noctalia config passes `noctalia config validate`; the plugin passes `noctalia plugins lint` and `luau-lsp` strict analysis; helper scripts run against fake sysfs trees and on aspen3.

## Affected Specs

- `aspen3-daily-driver-cockpit`: power profile, tablet mode, NVMe switch isolation, Noctalia v5 bar/plugins/validation, fleet cockpit, jump palette and capture.
- `workstation-power`: aspen3 idle suspend becomes battery-only.
