## Why

The Mac Pro can hand 4K VP9 frames to Honeykrisp without downloading them to the CPU first, but its stock FFmpeg has no libplacebo filter. The earlier driver qualification used the full FFmpeg build only as a probe.

## What changes

Expose `ffmpeg-asahi` on the Mac Pro as a separate system-profile link to the pinned FFmpeg with only `withPlacebo` enabled. Leave the installed `ffmpeg`, VA-API and Vulkan drivers, and device policy intact. The operator explicitly requests the decoder and Apple Vulkan ICD; no preview jobs are started automatically.

## Scope

Qualify SDR 4K VP9 Profile 0 to 1080p H.264 MP4. Only decoding and scaling are hardware accelerated in this recipe. Encoding still uses libx264 on the CPU.
