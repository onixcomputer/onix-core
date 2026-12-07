## Why

The Mac Pro already exposes both Apple Video Decoder (AVD) devices, but its system graphics environment does not expose the VA-API backend. The current boot also reports missing firmware for the USB Ethernet adapter and a missing signed wireless regulatory database.

## What Changes

Enable the proven VP9 VA-API decode path and add the two missing firmware inputs on this Mac only. Inspect the remaining devices and record which need a cable, console, corrected boot device tree, or upstream support.

## Impact

No radio association, speaker overrides, bootloader replacement, kernel change, interface reprobe, or reboot. Continue using pinned OpenSSH over Tailscale.
