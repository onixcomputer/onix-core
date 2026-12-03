## Why

Batched 2D single-precision complex transforms are measurably faster on the M2 Ultra GPU than the measured FFTW plans, including input upload and result download. The 1D control does not benefit from this path.

## What changes

Expose the locked clFFT SDK under `/etc/mac-pro-clfft` only on `britton-mac-pro`. Use the existing process-local OpenCL launcher and performance-core slice. Do not replace CPU FFT libraries, graphics drivers, default ICD or library search paths, device access, or boot and management inputs.
