## Why

The Mac Pro advertises 10-bit VP9 Profile 2 decode on its existing Asahi firmware. The current `ffmpeg-asahi` recipe only covers SDR sources, and treating a BT.2020 PQ stream as SDR produces incorrect previews.

## What changes

Expose a Mac-only file-backed `ffmpeg-asahi` filter for 4K BT.2020 PQ to 1080p limited-range BT.709. Decode into P010 on Apple AVD and pass it directly to Honeykrisp/libplacebo for scaling and tone mapping. Keep stock FFmpeg, the preview executable, all firmware, and the drivers unchanged. The recipe is explicitly selected; encoding stays on the CPU.
