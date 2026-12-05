# Wide defaults for the single-file encoders

## Why

The four single-file encoder launchers still default to one bank even though
their measured wide shapes are faster with byte-identical or quality-equal
output, and each has a dedicated pair launcher for parallel work: x264 0.62x,
AV1 0.86x, AVIF 0.98x, JPEG XL pack 0.94x. The operator approved flipping the
defaults; the bank selectors remain for isolation.

## What Changes

- `mac-pro-x264` and `mac-pro-av1` default to both performance clusters; `--bank 0|1` restore the banked shapes.
- `mac-pro-avif` defaults to both clusters with sixteen aom jobs.
- `mac-pro-jpeg-xl pack` takes an optional selector and defaults to
  `wide`; explicit `0|1|wide` still work.

## Impact

- Affected specs: `mac-pro-enc-wide-defaults` (MODIFIED `x264`, `av1`, `avif`, `jpeg-xl`)
- Affected code: `machines/britton-mac-pro/configuration.nix`
