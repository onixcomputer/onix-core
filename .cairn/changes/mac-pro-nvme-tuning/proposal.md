## Why

Cold model verification on the Mac Pro competes with queued bulk reads on its one Apple NVMe hardware queue. Increase read-ahead only if a measured brief test improves loaded cold reads without materially harming other measured access patterns.

## What changes

Set 1024 KiB of read-ahead only on the internal Apple NVMe disk backing the configured ext4 root. Apply on a Clan switch without rebooting, and restore the 128 KiB baseline when the unit is stopped or removed.

## Impact

The I/O scheduler, kernel, initrd, boot loader, other NVMe namespaces and management network are unchanged. This changes the read-ahead window for buffered I/O on the root disk, not storage capacity or the hardware queue count.
