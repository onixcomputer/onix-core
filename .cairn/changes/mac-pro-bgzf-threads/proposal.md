# Wider BGZF packing

## Why

The BGZF pack preset still runs four bgzip workers. On a 1 GiB fixture at
level 3, 24 workers finish in 0.58x the wall time at 1.8x CPU while the archive
bytes stay identical; 8/16 workers sit at 0.79x/0.66x. The machine has 16
performance and 8 efficiency cores and bgzip's block compression is
embarrassingly parallel.

## What Changes

- `bgzf-pack.opts`: `-@ 4` becomes `-@ 24`. Everything else (binary mode,
  level 3, index, stdout) is unchanged.

## Impact

- Affected specs: `mac-pro-bgzf-threads` (MODIFIED `onix.britton-mac-pro.bgzf-streams`)
- Affected code: `machines/britton-mac-pro/bgzf-pack.opts`
