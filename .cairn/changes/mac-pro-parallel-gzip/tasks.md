## Mac Pro parallel gzip compression

- [x] [serial] Measure native gzip-compatible compression in the existing performance-core slice. r[onix.britton-mac-pro.parallel-gzip]
  - The 137,400,320-byte archive took 3.113 s with stock gzip and 0.814, 0.414 and 0.224 s with four, eight and sixteen pigz compression workers (three rotated samples per arm). Four workers were the smallest passing budget. Stock gzip decoded every stream to the original SHA-256. The four-worker output was 37,987,696 bytes versus 38,052,354 bytes with gzip.
- [x] [serial] Build the exact Mac-only generation and verify existing profile, storage and boot inputs. r[onix.britton-mac-pro.parallel-gzip]
  - The `vgp8ji5a4xddw2xrckpjz5iz0y8xjgzg` closure adds the exact qualified AArch64 pigz 2.8 package (`pigz` and `unpigz`). All existing command links, including stock gzip, matched. Kernel, initrd, firmware, EFI hook, fstab, Nix settings, management units and resource slices were unchanged. `nixfmt` passed.
- [ ] [serial] Switch through Clan from main and qualify the installed command and the retained rollback slot. r[onix.britton-mac-pro.parallel-gzip]
