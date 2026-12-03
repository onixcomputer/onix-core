## Why

Workflows that require gzip archives use only one core with the stock compressor. The Mac Pro can complete those compressions faster with multiple performance cores without changing the archive format.

## What changes

Expose native `pigz` on the Mac Pro and document the measured worker count. Do not replace `gzip` or change default compression, CPU placement, or storage policy.
