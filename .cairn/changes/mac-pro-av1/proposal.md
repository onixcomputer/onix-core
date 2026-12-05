## Why

SVT-AV1 reaches only a fraction of its throughput when allowed to spread across every logical CPU on the Mac Pro. Pinning the encoder to one performance bank kept the stock preset's output size while cutting a 1080p encode from 4.75 s to 1.68 s at a third of the CPU.

## Scope

Add one opt-in Mac-only launcher for an AV1 Main 8-bit render. Keep stock FFmpeg, the AV1 preview preset, the x264/x265 launchers, CPU policy and boot unchanged.
