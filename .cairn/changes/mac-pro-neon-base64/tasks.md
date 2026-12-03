## Mac Pro native SIMD Base64 decode

- [x] [serial] Measure the native decoder against stock and identify physical SIMD dispatch. r[onix.britton-mac-pro.neon-base64]
  - GNU → simdutf median elapsed was 90.88 → 19.51 ms (unwrapped kernel) and 209.33 → 33.01 ms (wrapped binary), with exact binary output and the expected error exit on the invalid inputs tested. The physical Avalanche PMU reported 477 user-cycle samples, 90.15% in `simdutf::arm64::…::compress_decode_base64`. Environment override did not switch the implementation in this build; PMU attribution is the dispatch evidence.
  - ARM64 XZ reduced memory at lower worker counts, but no configuration reliably met all size or concurrent CPU/elapsed gates. The Base64 encoder also differed from GNU on trailing LF. Neither XZ nor encoder behavior changes here.
- [x] [serial] Build and qualify the exact Mac-only decoder closure. r[onix.britton-mac-pro.neon-base64]
  - Six exact runs gave GNU → simdutf elapsed medians of 90.31 → 18.93 ms and 209.22 → 32.95 ms. CPU medians were 90.11 → 18.79 ms and 208.62 → 32.74 ms. Peak RSS did not increase and remained below 24 MiB; every decoded digest and both wrapping cases matched. The ARM64 decoder accounted for 91.19% of 477 physical user-cycle samples.
  - The `8igbkrjd` toplevel adds only `/etc/mac-pro-fastbase64`, pointing to the exact signed simdutf CLI. Kernel, initrd, boot hook, firmware, profile commands and existing system and management entries match generation 75. Targeted formatting passed.
- [ ] [serial] Activate through Clan and verify installed decoding and rollback. r[onix.britton-mac-pro.neon-base64]
