## Why

The four-worker SHA-256 batch runs its workers unpinned, so they can land on efficiency cores. Pinning the worker pool to one performance bank cut a 1 GiB batch from 168 to 140 ms and CPU from 598 to 512 ms.

## Scope

Pin the existing `mac-pro-sha256sum` preset to bank 0 by default and add an optional `--bank 0|1`. Keep the four-worker budget, ordering, manifest format and stock tools unchanged.
