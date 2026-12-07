## Why

Keep the Mac Pro reachable if its USB Ethernet link drops, without moving normal traffic away from USB.

## What Changes

- Join the operator-authorized Wi-Fi profile using a supplicant limited to the Mac's onboard `wld0` radio.
- Keep the USB DHCP route ahead of the Wi-Fi route and keep the existing pinned Tailscale management endpoint.

## Impact

The authorized profile lives in root-only state on the Mac, not in the repository or Nix store. No Ethernet disconnect or reboot is needed to verify both paths.
