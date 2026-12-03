## Mac Pro fast gzip restore

- [x] [serial] Qualify native decompression and hardware cycle counts on real artifacts. r[onix.britton-mac-pro.fast-gzip-restore]
  - Four rotated runs per reader and writer restored the 137,717,760-byte tar. GNU gzip input took 468.828 → 160.363 ms, and pigz input 471.240 → 160.582 ms. Median user cycles fell by 71.5% and 71.3%; the Avalanche counters ran at least 99% of each sample. Every SHA-256 matched and the native decoder rejected the deliberately corrupt CRC.
- [x] [serial] Build the exact Mac-only closure and compare the retained boot, management, and profile inputs. r[onix.britton-mac-pro.fast-gzip-restore]
  - The `3fy767dkhmjwkl06xz8x9rh644gp87cy` closure adds only the link to the qualified AArch64 libdeflate 1.26 decoder. Existing command links (including gzip, gunzip, pigz and the AVD launcher), kernel, initrd, firmware, EFI hook, mounts, storage policy, management units and resource slices match generation 35. `nixfmt` passed.
- [x] [serial] Switch through Clan from main and verify installed restore behavior and recovery. r[onix.britton-mac-pro.fast-gzip-restore]
  - `onix-deploy --backend clan` activated generation 36 from `8fe2e73b76` in EFI slot 1. Canonical Cairn validation and all three gates passed. The boot ID, both EFI payloads, generation 35's slot 2 rollback, pinned management, storage health and runtime policies matched the baseline. No units failed.
  - The installed decoder matched the qualified binary. Four rotated live samples per reader and writer gave 469.722 → 161.160 ms for GNU gzip input and 481.746 → 162.594 ms for pigz input. User cycles fell by 71.4% and 71.3%. All sixteen decoded hashes matched staging; the decoder rejected the bad CRC and all temporary archives were removed.
