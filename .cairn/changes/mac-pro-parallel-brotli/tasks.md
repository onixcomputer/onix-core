## Mac Pro parallel Brotli

- [x] [serial] Measure independent Brotli jobs against serial encoding. r[onix.britton-mac-pro.parallel-brotli]
  - Serial / concurrent / separate-core medians were 695 / 384 / 374 ms on paired FFmpeg tars and 282 / 143 / 125 ms on generated JavaScript. Both concurrent paths passed the wall, CPU, RSS and exact-byte gates. The unpinned path avoids adding placement policy.
  - The Unicode probe exposed silent acceptance of a truncated UTF-16 file. The OpenCL denoiser missed matching fidelity and elapsed gates. Neither is deployed.
- [x] [serial] Build and qualify the exact native encoder link. r[onix.britton-mac-pro.parallel-brotli]
  - Six exact runs gave serial / concurrent / separate-core medians of 717.93 / 374.09 / 369.79 ms and 292.42 / 145.04 / 124.58 ms. Unpinned concurrent encoding reduced total process CPU from 715.45 to 691.25 ms and 291.12 to 271.21 ms. Summed peak RSS was 47.05 and 51.70 MiB. Exact compressed and restored digests and truncation rejection passed.
  - The `kzqs2km6` toplevel adds only `/etc/mac-pro-brotli`, pointing to the exact signed Brotli 1.2.0 executable. Kernel, initrd, boot hook, firmware, profile commands and all previous system and management entries match generation 76. Targeted formatting passed.
- [x] [serial] Activate through Clan and verify live encodes and retained rollback. r[onix.britton-mac-pro.parallel-brotli]
  - `onix-deploy --backend clan` activated `1ce27a026942` as generation 77 in EFI slot 2, without a reboot or new failed units. Generation 76 and its slot 1 payload remain intact. The rescue files, management, storage policy and existing utilities matched the baseline.
  - Six installed runs gave serial / concurrent / separate-core medians of 717.96 / 375.60 / 369.53 ms on the FFmpeg tars and 292.62 / 142.46 / 123.80 ms on generated JavaScript. Unpinned summed CPU fell from 715.56 to 694.08 ms and 291.06 to 269.83 ms, with summed peak RSS of 47.67 and 52.08 MiB. Compressed and restored digests, truncation rejection and unchanged inputs all passed. The transient service and RAM scratch were removed.
