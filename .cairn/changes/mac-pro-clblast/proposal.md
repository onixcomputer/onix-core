## Why

Dense FP32 matrix multiplication on the M2 Ultra GPU is faster than CPU OpenBLAS on the measured warmed workloads, even with input uploads and output readback. The same jobs use substantially less process CPU time.

## What changes

Expose the locked CLBlast SDK at `/etc/mac-pro-clblast` only on `britton-mac-pro`. Use the existing process-local OpenCL launcher to select the Apple GPU. Do not change BLAS defaults, global library or ICD search paths, graphics drivers, or render permissions.
