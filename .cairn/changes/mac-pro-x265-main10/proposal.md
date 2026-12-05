## Why

The banked x265 launcher only produces 8-bit Main, so 10-bit HDR sources fall back to stock FFmpeg or the root-only paired slices. On a 1080p10 fixture the same banked four-frame-thread pool encoded in 52% of stock wall time and 42% of its CPU.

## Scope

Add an optional `--main10` to `mac-pro-x265`, keeping the existing bank selector and height-aware threading. Keep stock FFmpeg, the paired HEVC slices, other launchers and system inputs unchanged.
