## Mac Pro parallel file hashing

- [x] [serial] Measure the pinned binary in the existing M2 Ultra performance slice. r[onix.britton-mac-pro.parallel-hashing]
  - At 1, 4, 8, and 16 workers, median cached throughput was 1.52, 5.94, 11.34, and 21.26 GiB/s. Cold medians were 1.38, 5.21, 6.43, and 6.44 GiB/s. Eight workers reached the cold plateau. File digests and the upstream reference matched in every arm.
  - Separate low-risk memory screens did not qualify: forcing 32 MiB mappings regressed the mapped lookup trial, and buffered tmpfs staging was only 12.4% faster than ext4 versus a 15% threshold. No memory policy changed.
- [x] [serial] Build and compare the exact Mac-only generation. r[onix.britton-mac-pro.parallel-hashing]
  - The `4ikbgy6w2riyirv282qx9jdcrfhkff49` closure adds the exact tested AArch64 `b3sum` 1.8.7 binary. Existing profile executables (including SHA-256), kernel, initrd, firmware, EFI hook, SSH and network units, and all resource slices matched generation 29. `nixfmt` passed.
- [ ] [serial] Switch from main through Clan; qualify the installed binary and preserve the prior boot slot. r[onix.britton-mac-pro.parallel-hashing]
