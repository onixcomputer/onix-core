## Mac Pro CLBlast SDK

- [x] [serial] Screen physical Apple GPU FP32 GEMM against the active CPU path. r[onix.britton-mac-pro.clblast]
  - The earlier Gaussian hardware-sampler screen was only 2–4% faster than the installed GPU filter and did not meet the deployment gates; it was not installed.
  - The signed CLBlast 1.6.3 library identified the Apple M2 Ultra on the unchanged generation 60 driver. In four warmed runs per arm, the best CPU versus GPU medians were 32.0 → 12.6, 89.5 → 66.5, and 39.4 → 26.9 ms for the three defined SGEMM shapes, including upload and readback. GPU process CPU time was 0.007–0.036 s versus 0.313–1.406 s for the fastest CPU arms. Every digest matched; the first GPU call took 204 ms.
- [x] [serial] Build the exact Mac-only SDK link and repeat the confined discovery, parity and speed checks. r[onix.britton-mac-pro.clblast]
  - The `08hprydy` closure adds only `/etc/mac-pro-clblast` to `/etc`. The profile, kernel, initrd, kernel parameters, firmware and EFI hook matched generation 60. `nixfmt`, the native system build, Nix signature verification and `pkg-config` discovery of the CLBlast headers and library passed.
  - The exact signed SDK ran unprivileged on the physical GPU. Best CPU versus GPU medians were 25.7 → 13.5, 88.2 → 67.9, and 40.6 → 26.6 ms. All outputs matched OpenBLAS, including the non-tile-aligned shape; CPU and wall-time gates passed with no new GPU or IOMMU faults.
- [ ] [serial] Switch through Clan from main and verify installed SGEMM performance and retained EFI recovery. r[onix.britton-mac-pro.clblast]
