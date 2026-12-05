## Why

`mac-pro-avif` hardcodes `-d 8`, so a 16-bit HDR or wide-gamut PNG handed to the banked lossless path is silently quantized to 8-bit instead of failing or preserving depth.

## What Changes

- Add `--depth 8|10` to `mac-pro-avif`, defaulting to 8 so existing commands and bytes are unchanged.
- Pass the selected depth to `avifenc`; the eight pinned aom workers, tiles, row-mt and lossless YUV444 shape stay as qualified.

## Impact

- Affected spec: banked lossless AVIF.
- Capability addition with a measured resource shadow no larger than the pinning baseline.
