## Why

The native `tiffcrop` path reads and decodes the entire tiled TIFF even for a small region. A random-access libvips crop can read the tiles it needs instead, avoiding most physical reads and full-image allocation.

## What changes

Expose the locked libvips executable and an opt-in single-worker crop preset on the Mac Pro. Leave general TIFF tools, filesystem behavior and the NVMe queue unchanged.
