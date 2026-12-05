# Sixteen-thread JPEG XL restore

## Why

Restore runs eight decode threads. On a 96 MP reconstructed-JPEG archive,
sixteen threads reconstruct the original JPEG in 0.944x the wall time at 1.04x
CPU with byte-identical output. This trade was explicitly selected by the
operator from the recorded options.

## What Changes

- `mac-pro-jpeg-xl restore`: `djxl --num_threads 16` (was 8). Pack and every
  other flag are untouched.

## Impact

- Affected specs: `mac-pro-jxl-restore16` (MODIFIED `onix.britton-mac-pro.jpeg-xl`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
