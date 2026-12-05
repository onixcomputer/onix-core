## Why

Unsharp sharpening is slice-threaded, but the Mac Pro default spreads it across every logical CPU. Four slice threads on one performance bank cut elapsed time by about 41% at both 1080p and 4K with bounded CPU.

## Scope

Add one opt-in Mac-only option file for a fixed luma/chroma unsharp. Keep stock FFmpeg, the downscale, BWDIF, atadenoise and x264 presets, CPU policy and boot unchanged.
