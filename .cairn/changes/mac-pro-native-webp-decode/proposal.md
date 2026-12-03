## Why

The general FFmpeg pipeline spends more CPU time and memory decoding individual lossless WebP stills than the native libwebp CLI. Keep the exact pixels, including hidden RGB at alpha zero.

## What changes

Expose the locked AArch64 decoder at `/etc/mac-pro-dwebp` on the Mac Pro only. Use it explicitly for trusted lossless stills. Existing commands, services and policies stay unchanged.
