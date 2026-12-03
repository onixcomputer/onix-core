## Operator use

In a project build shell with a compiler, `pkg-config`, OpenCL headers, and an ICD loader development library, link an OpenCL client explicitly against the Mac's CLBlast 1.6.3:

```sh
export PKG_CONFIG_PATH="/etc/mac-pro-clblast/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
clblast_libdir=$(pkg-config --variable=libdir clblast)
cc app.c $(pkg-config --cflags --libs clblast) -Wl,-rpath,"$clblast_libdir" -lOpenCL -o app
sudo systemd-run --wait --pipe --collect --slice=macproperformance.slice \
  --uid="$(id -un)" --working-directory="$PWD" -- \
  /run/current-system/sw/bin/mac-pro-opencl-run "$PWD/app"
```

Run the command from the ordinary account that already has render access; `sudo` submits the unit, and the application runs as that account. The client still creates an OpenCL GPU context, supplies buffers, and handles CLBlast status codes. The existing slice confines host-side transfers and driver workers to the P-cores without reserving them. Pinning only the client with `taskset` did not confine all driver threads and did not pass the 4096-square latency gate.

The launcher selects the existing Rusticl ICD for that command only. The SDK exposes a stable prefix, does not grant access to the renderer, and is not a drop-in OpenBLAS replacement. The first call can include program compilation. The measured win is for repeated FP32 `C=A×B` in the slice; unplaced, small, cold, or other-precision jobs are not covered.

## Qualification

Compare the pinned CLBlast `CLBlastSgemm` with the same OpenBLAS build at 16 and 24 threads. Rotate four warmed trials for each backend at `(M,N,K)` = `(2048,2048,2048)`, `(4096,4096,4096)`, and `(4096,2048,3072)`. Time GPU upload, multiply, and blocking readback into host memory. Require the physical Apple M2 Ultra device, identical output digests on exactly representable inputs, sampled independent dot products, and at least 20% lower median wall time and 75% lower median process CPU time than the best CPU arm for each shape. Check one non-tile-aligned shape for correctness only. Record first GPU calls separately.

Verify the signed package before switching. For the installed proof, run two bounded unprivileged transient units: the GPU client in `macproperformance.slice`, with every thread's effective mask within its P-cores, and a separate unrestricted CPU client with passive OpenMP waits between trials. Check readback parity, GPU/IOMMU faults, and cleanup.
