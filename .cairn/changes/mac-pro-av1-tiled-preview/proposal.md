## Why

Constraining software AV1 decode to CPU banks did not improve makespan for paired 4K jobs. Encoding 1080p previews with a 2×2 tile grid instead gives dav1d more work it can decode in parallel at the same worker count, with little difference in measured size or fidelity.

## What changes

Publish the opt-in `/etc/ffmpeg-asahi/av1-tiled-preview.params` on `britton-mac-pro`. Keep the encoder's current preview parallelism level and provide the tile parameters as a plain SVT-AV1 option string. Leave the default preview commands, decoder allocation, CPU placement, FFmpeg packages, and kernel unchanged.
