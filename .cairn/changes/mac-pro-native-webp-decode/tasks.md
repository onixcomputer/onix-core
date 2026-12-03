## Mac Pro native lossless WebP decode

- [x] [serial] Screen native AArch64 lossless WebP decode with exact RGBA readback. r[onix.britton-mac-pro.native-webp-decode]
  - FFmpeg → native medians were 81.7 → 20.4 ms and 239.8 → 64.4 ms on 1080p and 4K. All decoded samples matched. Native and native `-noasm` were nearly equal, so the result does not establish an assembly-specific gain.
  - Stock SHA-512 already uses libcrypto; earlier measurements found no native CLI advantage. ProRes missed the elapsed or RSS gate with one or more frame workers; Vulkan BWDIF used more CPU and changed retained chroma rows. No settings from those screens ship.
- [x] [serial] Build and qualify the exact Mac-only decoder link. r[onix.britton-mac-pro.native-webp-decode]
  - Eight alternating exact runs gave FFmpeg → native elapsed medians of 81.06 → 20.45 ms at 1080p and 239.66 → 64.32 ms at 4K. CPU fell from 80.95 → 20.34 ms and 239.23 → 64.11 ms; peak RSS fell from 71.05 → 19.78 MiB and 148.72 → 68.34 MiB. Both PAM readbacks were byte-exact.
  - The `6ms0fps8` toplevel adds only `/etc/mac-pro-dwebp`, pointing at the tested libwebp 1.6.0 executable. Profile commands, kernel and initrd, boot hook, firmware, and all previous /etc entries match generation 74. Targeted formatting passed.
- [x] [serial] Activate through Clan and verify live decoding and retained rollback. r[onix.britton-mac-pro.native-webp-decode]
  - `onix-deploy --backend clan` activated `9193f9b537f8` as generation 75 in EFI slot 2, without a reboot or new failed units. Generation 74 and its slot 1 EFI payload remain intact. The rescue assets, management services, storage checks, and existing media commands matched the baseline.
  - Eight installed runs per arm reproduced both encoded and full RGBA digests. FFmpeg → native medians were 81.22 → 20.64 ms and 239.61 → 64.25 ms (elapsed), and 81.19 → 20.52 ms and 239.14 → 64.01 ms (CPU). Peak RSS fell from 71.05 → 19.72 MiB and 148.61 → 68.34 MiB. Temporary service and RAM fixtures were removed.
