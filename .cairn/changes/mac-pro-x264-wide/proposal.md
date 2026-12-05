# Wide single-file x264

## Why

A single fast H.264 render is pinned to one eight-core bank. On a 1080p59.94
clip the same render takes 790 ms banked and 487 ms across both performance
clusters (0.617x) at 1.06x CPU and +0.01 dB; on 4K it is 0.624x. The bank
selector exists so two independent jobs can split the clusters, and the paired
launcher covers that case; a single job otherwise leaves half the machine idle.

## What Changes

- Accept `--bank wide` (both performance clusters, 4-11,16-23) alongside
  `0` and `1`. The default stays bank 0 and the pair launcher is unchanged.

## Impact

- Affected specs: `mac-pro-x264-wide` (MODIFIED `onix.britton-mac-pro.x264`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
