## Mac Pro MagicYUV editing intermediate

- [x] [serial] Screen native lossless codecs against the two FFV1 controls and select a bounded preset. r[onix.britton-mac-pro.magicyuv]
  - Four rotated runs on 1080p59.94 4:2:0 and 4K30 4:2:2. Stock FFV1 / four-thread bank FFV1 / MagicYUV encode medians were 238.6 / 390.9 / 76.6 ms and 421.7 / 1169.7 / 218.2 ms. MagicYUV 4K peak encoder RSS was 461.3 MiB. Ut Video and FFVHuff exceeded the 4K memory cap; intra-only x264 missed the speed gate.
  - Both MagicYUV files decoded byte-for-byte, retained exact seeks and qualified frame metadata. They were 29.7% and 19.5% larger than FFV1. Select MagicYUV gradient with four workers.
- [x] [serial] Build and qualify the exact staged preset and container workflow. r[onix.britton-mac-pro.magicyuv]
  - The `8y63qjbn` closure adds only `/etc/mac-pro-magicyuv.opts`. Existing `/etc` entries, FFmpeg and profile, kernel, initrd, firmware and boot hook matched generation 100. Targeted `nixfmt` passed.
  - Six exact staged rotations gave stock FFV1 → preset encode medians of 254.3 → 75.9 ms and 429.2 → 217.2 ms. Preset peak encoder RSS was 115.5 and 474.0 MiB. Both full round trips, two seeks per clip, cadence and tags passed; the documented command also round-tripped both tagged FFV1 input files without explicit color-tag overrides.
- [x] [serial] Activate through Clan and verify the installed preset and previous EFI slot. r[onix.britton-mac-pro.magicyuv]
  - `onix-deploy --backend clan` activated `a8c4214d4d3b` as generation 101 in EFI slot 2. No reboot or new failed units. Generation 100's profile and slot 1 payload, rescue files, storage, management and prior tools matched.
  - Six live rotations per arm gave stock FFV1 → MagicYUV encode medians of 273.7 → 80.5 ms at 1080p and 433.9 → 216.8 ms at 4K; decode medians were 606.5 → 166.2 and 1944.5 → 647.5 ms. Peak encoder RSS was 116.1 and 481.5 MiB. Both file sizes matched staging, as did the raw round trips, exact seeks, packet timing, tags and tagged-input smoke. Transient workloads and fixtures were removed.
