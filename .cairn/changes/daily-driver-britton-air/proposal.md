## Why

`britton-air` is configured as a lid-awake remote builder rather than a laptop. Its Underclass tunnel and OMP provider dial britton-desktop's LAN address `192.168.1.252`, so the shared model pool breaks on any other network and launchd restarts the failing tunnel every ten seconds. Its nested `linux-builder` VM reserves 8 GiB RAM, 6 cores and a 40 GiB disk image, even though `allowedConsumers = []` keeps every client off it and `britton-mac-pro` now builds `aarch64-linux` natively. `pmset -c disablesleep 1` stops the laptop from sleeping when the lid closes. `modules/swarm-news/client.nix` is imported twice, and Britton's Niri key bindings have no macOS equivalent. Deploying the laptop still takes the five manual steps in AGENTS.md.

## What Changes

- Point the Underclass tunnel and the OMP provider's key read at britton-desktop's tailnet address `100.110.43.11`, keeping the `britton-desktop.local` host-key alias. Both bypass SSH multiplexing, and the tunnel gets a connect timeout and a 30 s launchd throttle.
- Route the interactive SSH aliases for `britton-desktop`, `aspen3`, `aspen1` and `britton-mac-pro` over the tailnet with keepalives, connection multiplexing and the `framework` key. Pin each host's Clan-vars host key in `/etc/ssh/ssh_known_hosts` under its names and tailnet address.
- Remove `nix.linux-builder` and the lid-awake hack. Set pmset sleep timers for AC and battery, re-enable lid sleep explicitly, and delete the retired VM's `/var/lib/linux-builder` image once its daemon is gone.
- Remove the duplicate swarm-news import.
- Add an AeroSpace configuration that is derived from `keymap.ncl` through a new `aerospace-keybinds.ncl`, so the navigation, workspace, launch, close and fullscreen chords match aspen3's Niri.
- Add `machines/britton-air/deploy-britton-air.sh`, which runs the AGENTS.md remote-evaluation deploy over Tailscale while holding the `britton-air system` Kiln claim and restores the previous system if activation fails.

## Impact

This changes only `machines/britton-air/` and this change package. The fleet builder checks do not change: `britton-air` stays a builder target with `allowedConsumers = []`, and no NixOS client routes to it. The laptop keeps nixpkgs' Nix because `inventory/tags/common/shared-nix.nix` deliberately enables `wasm-builtin` only on NixOS.
