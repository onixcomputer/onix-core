## Why

Both AVIF launchers hardcode a 2×2 tile layout. At 4K with eight aom workers a 4-row × 2-column layout is 10.5% faster because the row split gives the workers more independent work, at a cost of 0.011% archive size; no tiles at all is twice as slow, and 4×4 adds nothing but size.

## What Changes

- Change `--tilerowslog2` from 1 to 2 in `mac-pro-avif` and `mac-pro-avif-pair`.
- Columns, workers, depth, lossless flags and validation are untouched; the external lossless option file used by the tiled preset is not part of this change.

## Impact

- Affected specs: banked lossless AVIF and paired lossless AVIF.
- 4K lossless AVIF encodes gain 10% wall at a negligible size delta.
