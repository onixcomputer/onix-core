## Why

The Mac Pro's active 1GbE management adapter runs through a USB 2.0-only dock path. Its kernel recognizes RTL8156 2.5GbE adapters, but the driver-declared RTL8156 files are absent. A spare connected directly over USB 3 should not depend on the current dock for recovery.

## What changes

Include the two RTL8156 blobs from the existing `linux-firmware` pin in the Mac's small Realtek bundle. Retain the active RTL8153B blob byte-for-byte. Make no kernel, network, or driver-binding changes.
