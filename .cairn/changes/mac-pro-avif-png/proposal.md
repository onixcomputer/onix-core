## Why

Restoring a lossless AVIF still to PNG spends time both in AV1 decoding and PNG compression. Limit native dav1d to four jobs on the first performance bank and use PNG compression level 3 for faster scratch restores without losing pixel data.

## Scope

Expose the existing native decoder plus an opt-in Mac-only option file. Preserve all default codecs, image tools, CPU policy, kernel and boot and management inputs.
