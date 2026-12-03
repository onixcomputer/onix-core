## Why

Restoring ordinary bzip2 tar archives with the stock decoder uses one core. Independent bzip2 blocks can be decoded on multiple M2 Ultra cores without changing existing archive bytes or repacking them.

## What changes

Expose the locked AArch64 `lbzip2` package on the Mac Pro and qualify an explicit two-worker restore. Preserve stock bzip2, the other archive and media commands, and all kernel, scheduler, storage, and management settings.
