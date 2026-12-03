## Why

Synchronized copies of large RAM-staged artifacts into ext4 fill the page cache on the Mac Pro. On the internal Apple NVMe, larger direct writes eliminated destination cache residency and cut the wall and CPU cost of a synchronized copy.

## What changes

Offer an opt-in `mac-pro-nvme-write` command on `britton-mac-pro`. Write a new file from a stable, freshly opened regular input, using 64 MiB direct writes for the page-aligned portion and preserving any unaligned tail. Publish only the complete file and refuse replacement. Leave mounts, scheduler, queue, and normal copy commands unchanged.
