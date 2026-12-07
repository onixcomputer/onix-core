## Why

The Mac Pro exposes an Asahi render node, but its headless configuration does not install the Mesa driver environment. It also has no swap, and its 24-job Nix default gives each derivation all CPU cores by default.

## What Changes

- Enable the pinned Mesa Asahi graphics drivers without starting a desktop session.
- Add bounded, RAM-only compressed swap for transient pressure and size local Nix build concurrency for this 24-core host.

## Impact

Only `britton-mac-pro` changes. Keep the existing CPU governor, NVMe scheduler, weekly trim, USB and Tailscale paths, and both boot loaders. Do not repartition or reboot the Mac.
