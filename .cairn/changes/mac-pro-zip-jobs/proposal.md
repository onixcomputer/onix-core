# Sixteen-worker artifact ZIPs

## Why

The fast artifact writer runs pigz with two processes, inherited from the
Info-ZIP comparison preset. On a 512 MiB text artifact, sixteen pigz workers
finish in 130 ms against 684 ms at two (0.19x) with a 0.0003% size change and
identical member bytes; 24 workers oversubscribe the performance cores and are
slower than 16.

## What Changes

- `mac-pro-zip-artifact` passes `-p 16` instead of `-p 2`. Level, ZIP format
  and single-member shape are unchanged.

## Impact

- Affected specs: `mac-pro-zip-jobs` (MODIFIED `onix.britton-mac-pro.zip-artifact-fast`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
