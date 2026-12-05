# Wide single-file AV1

## Why

A single SVT-AV1 render is pinned to one eight-core bank with `lp=4:pin=1`.
Across both performance clusters with `lp=8:pin=1` the same 1080p and 4K
renders finish in 0.905-0.915x wall time (+6% CPU) while the decoded frames and
container size are identical. The bank selector stays for two-job workflows.

## What Changes

- Accept `--bank wide` on `mac-pro-av1`, which pins to both performance
  clusters and passes `lp=8:pin=1`; `0`/`1` keep `lp=4:pin=1`. Default stays
  bank 0 and the pair launcher is unchanged.

## Impact

- Affected specs: `mac-pro-av1-wide` (MODIFIED `onix.britton-mac-pro.av1`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
