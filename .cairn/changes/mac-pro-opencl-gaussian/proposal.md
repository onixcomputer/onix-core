## Why

The Apple GPU can free CPU time during 7×7 Gaussian video filtering. The measured OpenCL path sustains 30 fps at 1080p with frame-wide fidelity to the matched CPU kernel, despite taking longer in isolation.

## What changes

Add an opt-in launcher that selects the locked Mesa Rusticl ICD for one command, and an FFmpeg Gaussian preset for 8-bit planar 4:2:0 input. Do not change the system ICD search path, graphics package, device access, other filters, or FFmpeg defaults.
