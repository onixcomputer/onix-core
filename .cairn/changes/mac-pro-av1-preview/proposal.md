## Why

An AV1 preview can use the Mac Pro's existing Apple decoder and GPU scaling, but encoding can still dominate when using libaom. The installed ARM64 build of SVT-AV1 offers a faster CPU path without a new driver or package.

## What changes

Add opt-in `mac-pro-avd-run --av1-preview` for video-only 8-bit SDR Matroska streams after the existing transform. Leave the H.264 mode, raw argument path, decoder isolation, device access, and all system defaults unchanged.
