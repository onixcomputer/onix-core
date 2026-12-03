## Why

The Apple GPU can upscale SDR archives to UHD in real time while leaving more M2 Ultra CPU capacity for concurrent encoding and other jobs. The software path is still faster when the CPU is idle.

## What changes

Add one opt-in FFmpeg Vulkan Spline36 preset to the Mac Pro. Reuse its existing FFmpeg and Asahi driver. Do not change decoding, encoding, services, device permissions, or defaults.
