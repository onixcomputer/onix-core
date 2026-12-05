## Why

Adaptive temporal averaging denoise is slice-threaded, but the Mac Pro default spreads filter work across every logical CPU. Four slice threads on one performance bank measured roughly 3.6–3.7× faster than stock with less CPU and bounded memory.

## Scope

Add one opt-in Mac-only option file. Keep stock FFmpeg, the downscale and BWDIF presets, CPU policy and boot unchanged.
