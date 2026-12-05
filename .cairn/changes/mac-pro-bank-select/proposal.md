## Why

Every render launcher is pinned to CPUs 4–11. Two renders started together therefore contend on one bank and take 59% longer than one, although the Mac Pro has a second performance bank (16–23) sitting idle. Splitting a pair across the banks ran each job at solo speed in the probe (0.316 s versus 0.480 s pair completion).

## Scope

Add an optional `--bank 0|1` selector to the four render launchers (x264, x265, AV1, lossless AVIF). Keep the default bank, the qualified settings, stock FFmpeg, other presets, CPU policy and boot unchanged.
