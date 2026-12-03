## Mac Pro parallel 16-bit PNG compaction

- [x] [serial] Screen the native PNG optimizers and select a bounded workload. r[onix.britton-mac-pro.parallel-png]
  - VP9 row/tile controls and short OpenCL denoising trials did not qualify. The 8-bit RGBA batch missed the CPU gate at the default effort and the file-size gate at effort 10; do not recommend either for RGBA.
  - On the signed ARM binaries at effort 10, the patterned grayscale batch took 13,550.6 ms with OptiPNG, 3,193.4 ms with one-worker Oxipng, and 1,598.6 ms with two workers. Eight workers only reduced this to 1,453.4 ms, with more peak memory. The two outputs were both 6% smaller than OptiPNG's and decoded sample hashes and metadata matched.
- [x] [serial] Build the exact Mac-only configuration and qualify both 16-bit batches against the same controls. r[onix.britton-mac-pro.parallel-png]
  - The `n5kyxl29` closure adds only `/etc/mac-pro-oxipng` under `/etc`, pointing to the tested cache-signed 10.2.1 output. System profile, units, kernel, initrd, kernel parameters, firmware and EFI hook match generation 65. Targeted `nixfmt` and signature checks passed.
  - Four rotated trials per arm with the exact binary gave 13,557.5 → 3,185.3 → 1,607.4 ms (patterned) and 3,134.2 → 1,639.5 → 828.3 ms (depth), OptiPNG → one-worker → two-worker Oxipng. Two-worker CPU time fell from 13.522 to 3.193 and 3.126 to 1.649 s; peak RSS was 83.83 and 71.92 MiB. Every output matched its 16-bit samples and metadata; compressed outputs were 6.1–6.2% and 38.6–38.8% smaller, respectively. The input digests were unchanged and the invalid input produced no output.
- [ ] [serial] Deploy through Clan and verify installed PNG compaction and retained EFI recovery. r[onix.britton-mac-pro.parallel-png]
