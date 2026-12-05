## Why

4K-to-1080p proxies spend most of their time in the CPU scaler. The Mac Pro's default ScalableFilter threads span every logical CPU, including efficiency cores, and measured slower than two slice threads on one performance bank.

## Scope

Add one opt-in Mac-only option file for a spline 4K→1080p downscale. Keep stock FFmpeg, Vulkan upscaling, the BWDIF preset, CPU policy and boot unchanged.
