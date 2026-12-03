## Why

The Mac Pro's single-worker libdeflate command is fast on modest gzip files but allocates the complete decoded buffer. Large gzip archives can use multiple M2 Ultra CPU cores and avoid that whole-file allocation without changing the gzip format.

## What changes

Offer an explicit `mac-pro-gunzip-parallel` command for existing regular gzip files. Use the locked AArch64 rapidgzip decoder with four decode workers and CRC verification. Leave `gzip`, `pigz`, `libdeflate-gunzip`, kernel, services, and hardware policies unchanged.
