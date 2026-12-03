## Why

Parallel `pigz` speeds up making gzip archives, not the DEFLATE work when restoring a normal single-member archive. For bounded local artifacts, pinned AArch64 libdeflate uses fewer CPU cycles to recover the same bytes.

## What changes

Expose only `libdeflate-gunzip` on the Mac Pro. Keep `gzip`, `gunzip`, `pigz`, streaming workflows, and system resource policies unchanged.
