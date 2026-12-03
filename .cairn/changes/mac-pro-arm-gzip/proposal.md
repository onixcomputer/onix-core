## Why

On the M2 Ultra, pigz linked to the ARM-optimized zlib-ng compatibility library compresses archives and build logs faster than stock pigz. The faster implementation produces larger streams on the tested inputs, and compressed lengths can vary by a few bytes even with headers normalized.

## What changes

Add the opt-in `mac-pro-pigz-fast` command on `britton-mac-pro`; leave stock `gzip`, `pigz`, `unpigz`, and the rest of the host's library selection unchanged. Use the faster command when compression time matters more than archive size or repeatable compressed bytes.
