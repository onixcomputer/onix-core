# Wide single-file AVIF

## Why

A single lossless AVIF encode is pinned to one eight-core bank with eight aom
workers. On 4K fixtures, sixteen workers across both performance clusters
encode in 0.976-0.979x the wall time with byte-identical output; the gain is
small because aom's row threading saturates before sixteen jobs, but it is
free and the wide mode completes the encoder family.

## What Changes

- `mac-pro-avif` accepts `--bank wide`: both performance clusters with sixteen
  aom jobs. Default stays bank 0 with eight jobs.

## Impact

- Affected specs: `mac-pro-avif-wide-single` (MODIFIED `onix.britton-mac-pro.avif`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
