## Why

Graphical workstations currently hide boot work behind Plymouth. Bootvine exposes pending systemd jobs, ordering relationships, and failures during initrd, stage 2, and shutdown. The repository's root nixpkgs revision `4fe25e12eb9f4c744966dd3de5a05246cf098601` predates the native Bootvine module merged on 2026-11-12.

## What Changes

- Pin upstream Bootvine 0.1.3 at `a7e33b453a82ecfe9e98d060008b3b20b6924f62` and reuse the root nixpkgs and rust-overlay inputs.
- Import its NixOS module through the existing shared `greeter` tag and enable it by default on britton-desktop, aspen3, bonsai, and britton-fw.
- Replace that tag's Plymouth splash with Bootvine, retain early kernel errors, and let Bootvine manage systemd status output while drawing.
- Preserve greetd sessions, PAM, keyring, storage, disk unlock, and initrd SSH configuration. Leave servers, Darwin, and the unused COSMIC tag unchanged.

## Impact

- **Files**: `flake.nix`, `flake.lock`, `inventory/tags/greeter.nix`, and native Cairn specifications.
- **Behavior**: Bootvine uses tty12 for boot/shutdown progress and yields to the display manager. Normal boot, initrd continuity, encrypted-volume prompts, and shutdown integration come from the pinned upstream module and package rather than duplicated local services.
- **Risk**: This changes the boot display for the four greeter machines. The timeline is an operational aid, not a precision profiler. No production machine is deployed or rebooted as part of adding the configuration.
- **Verification**: Check input-lock isolation, evaluate the affected boot settings and an isolated real NixOS greeter configuration, build the Bootvine package, and run the upstream slow-services VM scenario if the Nix environment permits it. Record any environmental blocker without claiming unobserved runtime behavior.
