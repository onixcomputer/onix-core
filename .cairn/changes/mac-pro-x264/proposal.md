## Why

Stock FFmpeg lets x264 size its thread pool from every logical CPU. On the Mac Pro that spans efficiency cores and needs far more CPU and memory than a render confined to one performance bank. Pinning the whole process to CPUs 4–11 measured faster wall time at roughly 40% of the CPU.

## Scope

Add one opt-in Mac-only launcher for a fixed fast H.264 render. Keep stock FFmpeg, the BWDIF, downscale and atadenoise presets, CPU policy and boot unchanged.
