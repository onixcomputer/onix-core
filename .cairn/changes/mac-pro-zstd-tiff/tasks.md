## Mac Pro native Zstandard TIFF

- [x] [serial] Screen matched TIFF codecs with exact full-sample readback. r[onix.britton-mac-pro.zstd-tiff]
  - Two screened Deflate → Zstandard level 3 medians were 250.80 → 110.56 ms on texture and 165.86 → 25.75 ms on line art. The level-1 texture TIFF exceeded the size gate; level 6 missed the texture speed gate. Level 3 passed both fixtures. All restored pixels and checked tags matched.
- [x] [serial] Build and qualify the exact native utility and option file. r[onix.britton-mac-pro.zstd-tiff]
  - Four exact Deflate → Zstandard runs gave median encode times of 250.13 → 110.74 and 166.04 → 26.03 ms, with decode at 43.05 → 43.85 and 20.75 → 19.63 ms. TIFFs were 7.9% and 5.6% smaller; encode CPU fell to 110.22 and 25.91 ms. Peak RSS was at most 55.77 MiB. Full pixel digests, TIFF fields, encoded digests and unchanged inputs matched the screen.
  - The `yid1b6ma` toplevel adds only `/etc/mac-pro-tiffcp` and `/etc/mac-pro-tiff-zstd.opts`. The pinned signed libtiff 4.7.2 executable and option bytes match. Kernel, initrd, boot hook, firmware, profile commands and existing entries match generation 78. Targeted formatting passed.
- [ ] [serial] Activate through Clan and verify installed repacks and retained rollback. r[onix.britton-mac-pro.zstd-tiff]
