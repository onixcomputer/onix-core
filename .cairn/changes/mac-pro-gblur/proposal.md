## Why

Gaussian blur is a common defocus and background treatment. Stock FFmpeg spreads its slices over every logical CPU; four slice threads on one performance bank cut elapsed time to about 35% at the same CPU and identical frames.

## Scope

Add one opt-in Mac-only option file. The sharpen change measured gblur but scoped it out; this change adopts it with its own qualification. Keep stock FFmpeg, sharpen, denoisers, encoders, CPU policy and boot unchanged.
