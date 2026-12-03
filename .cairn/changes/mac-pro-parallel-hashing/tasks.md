## Mac Pro parallel file hashing

- [x] [serial] Measure the pinned binary in the existing M2 Ultra performance slice. r[onix.britton-mac-pro.parallel-hashing]
  - At 1, 4, 8, and 16 workers, median cached throughput was 1.52, 5.94, 11.34, and 21.26 GiB/s. Cold medians were 1.38, 5.21, 6.43, and 6.44 GiB/s. Eight workers reached the cold plateau. File digests and the upstream reference matched in every arm.
  - Separate low-risk memory screens did not qualify: forcing 32 MiB mappings regressed the mapped lookup trial, and buffered tmpfs staging was only 12.4% faster than ext4 versus a 15% threshold. No memory policy changed.
- [x] [serial] Build and compare the exact Mac-only generation. r[onix.britton-mac-pro.parallel-hashing]
  - The `4ikbgy6w2riyirv282qx9jdcrfhkff49` closure adds the exact tested AArch64 `b3sum` 1.8.7 binary. Existing profile executables (including SHA-256), kernel, initrd, firmware, EFI hook, SSH and network units, and all resource slices matched generation 29. `nixfmt` passed.
- [x] [serial] Switch from main through Clan; qualify the installed binary and preserve the prior boot slot. r[onix.britton-mac-pro.parallel-hashing]
  - `onix-deploy --backend clan` activated generation 30 from `eb487ddcef` in EFI slot 1. Cairn validation and all three gates passed. Generation 29's slot 2, both EFI payload timestamps, boot ID, recovery hashes, pinned SSH, routes, device policy, NVMe health, and CPU controls matched the baseline. No new units failed.
  - The deployed symlink resolved to the qualified AArch64 binary. Four trials per arm measured 1.53 → 11.59 GiB/s cached and 1.24 → 6.46 GiB/s cold for one → eight workers. Each cold run fetched exactly 2 GiB from storage. All 16 file digests and the reference vector matched, and the probe removed its disposable file.
