## Operator use

From a project build shell with a compiler, `pkg-config`, OpenCL headers, and an ICD loader development library, link an explicit clFFT client:

```sh
export PKG_CONFIG_PATH="/etc/mac-pro-clfft/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
clfft_libdir=$(pkg-config --variable=libdir clFFT)
cc app.c $(pkg-config --cflags --libs clFFT) -Wl,-rpath,"$clfft_libdir" -lOpenCL -o app
sudo systemd-run --wait --pipe --collect --slice=macproperformance.slice \
  --uid="$(id -un)" --working-directory="$PWD" -- \
  /run/current-system/sw/bin/mac-pro-opencl-run "$PWD/app"
```

Run as the ordinary account that already has access to the render node. Use a 2D, interleaved FP32 complex, out-of-place forward plan with contiguous buffers and explicit batch distances. Bake once and reuse the plan; the first bake can cost more than a CPU operation. Keep data on the GPU when the rest of the pipeline runs there. The launcher does not grant access, choose a CPU fallback, or replace FFTW. The measured 1D audio control remains a CPU workload.

## Qualification

Rotate four warm trials each for 16 × 512² and 4 × 1024² complex images. Compare eight- and sixteen-thread measured FFTW plans on the same P-core slice against resident clFFT and clFFT including a blocking upload and download. Require at least 40% lower resident median elapsed, at least 15% lower median elapsed with transfers, and at least 75% less median process CPU time with transfers than the CPU comparison. Record plan bake separately. For both image batches, a small non-square correctness control, and the 1D negative control, verify every complex output component against FFTW, normalized RMS and peak errors at most 2e-6, and independent sums for DC bins at both ends of each batch. Require the physical Apple GPU, unchanged render access, no new GPU/IOMMU faults, and removal of transient state. Repeat with the exact SDK and through its installed path.
