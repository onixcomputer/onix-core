## Why

The Mac Pro can repack 16-bit RGB TIFF stills faster with native Zstandard than with libdeflate, while retaining the same pixels and tested tags. Level 3 reduced both processing time and file size in the screened workloads.

## What changes

Expose the locked native TIFF utility and an opt-in level-3 Zstandard preset only on this host. Do not change existing file formats, defaults, mounts or services.
