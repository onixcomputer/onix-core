## Why

Manage the 2023 Apple Silicon Mac Pro through Clan without replacing its existing macOS installation.

## What Changes

- Preserve the verified Darwin generation as a rollback OS. Register the native NixOS install as the active `aarch64-linux` Clan target.
- Use the verified fleet operator SSH key for administration; preserve the existing local macOS account.
- Register new NixOS generations without replacing the working Asahi and GRUB boot chain.
- Use the Mac Pro's Tailscale address for normal Clan management, with strict verification of the native OpenSSH host key. Retain the USB LAN address as an explicit fallback.

## Impact

Only this Mac, its inventory record, and the operator controller's SSH host-key pin change. Clan updates do not redeploy another host or alter the partition layout, macOS, or Apple boot policy.
