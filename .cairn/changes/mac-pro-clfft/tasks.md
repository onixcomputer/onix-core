## Mac Pro clFFT image batches

- [x] [serial] Identify the physical GPU and select a workload that benefits from clFFT. r[onix.britton-mac-pro.clfft]
  - Rusticl already advertised `cl_khr_fp16`; no feature override was needed. The 1D 8,192-point control was faster on FFTW than even the resident GPU, so it is not an offload target.
  - On the signed clFFT SDK, four rotations gave fastest CPU → GPU with transfers of 18.89 → 12.28 ms (16 × 512²) and 21.91 → 13.76 ms (4 × 1024²). Resident GPU medians were 1.51 and 1.75 ms. Every complex component was checked; both relative error metrics were below 2.4e-7. The small rectangular correctness control also passed.
- [x] [serial] Build the exact Mac-only SDK link, compare host inputs and qualify the signed artifact. r[onix.britton-mac-pro.clfft]
  - The `n2d2vwap` closure adds only `/etc/mac-pro-clfft` to `/etc`. The profile, kernel, initrd, kernel parameters, firmware and EFI hook match generation 64. Targeted `nixfmt`, signature verification and `pkg-config` discovery passed. The package's `lib64` link resolves to the same signed library as `lib`.
  - The exact signed SDK repeated both 2D bounds: fastest CPU → GPU with transfers was 18.61 → 13.19 and 24.00 → 14.12 ms; resident medians were 1.60 and 1.76 ms. Both image batches, the rectangular control and the 1D control matched FFTW within the error thresholds, with no new GPU or IOMMU faults.
- [ ] [serial] Deploy through Clan and verify installed image performance and retained EFI recovery. r[onix.britton-mac-pro.clfft]
