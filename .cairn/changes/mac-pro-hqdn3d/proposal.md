## Why

hqdn3d is the cheap temporal denoiser in the Mac Pro toolkit, but stock FFmpeg spreads its slices over every logical CPU. Two threads on one performance bank cut a third of the elapsed time at slightly lower CPU, with a small memory increase.

## Scope

Add one opt-in Mac-only option file complementing the stronger atadenoise preset. Keep stock FFmpeg, atadenoise, sharpen, downscale, BWDIF, the encoders, CPU policy and boot unchanged.
