## Why

Generating a small thumbnail from a large JPEG need not reconstruct the full pixel buffer. On the Mac Pro, quarter-resolution native decoding lowers processing time and memory without requiring an additional image stack.

## What changes

Expose an opt-in JPEG thumbnail command on the Mac Pro. Reuse the deployed ARM64 FFmpeg, decode at quarter width and height, and fit the result inside 1024 × 1024. Preserve the native FFmpeg command, other media paths and host policies.
