# Wide single-file JPEG XL packing

## Why

A single JPEG XL pack is pinned to one bank with eight cjxl threads. Across
both performance clusters with sixteen threads the same 96 MP JPEG packs in
0.94x the wall time and produces a byte-identical archive.

## What Changes

- `mac-pro-jpeg-xl pack` accepts `wide` as its selector: both clusters, sixteen
  threads. `0`/`1` keep eight banked threads; the pair launcher is unchanged.

## Impact

- Affected specs: `mac-pro-jxl-pack-wide` (MODIFIED `onix.britton-mac-pro.jpeg-xl`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
