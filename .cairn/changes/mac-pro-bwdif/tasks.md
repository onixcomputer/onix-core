## Mac Pro native BWDIF

- [x] [serial] Compare physical Vulkan and native CPU paths with both field orders. r[onix.britton-mac-pro.bwdif]
  - Vulkan preserved cadence and every retained luma scanline but consumed 0.76–0.91 s of CPU versus 0.30–0.35 s for eight-thread CPU BWDIF. The left-sited graphics clip also missed the chroma gate (28.83–35.89 dB minimum V-plane PSNR, depending on Vulkan chroma settings). Do not ship Vulkan for this path.
  - Eight rotated CPU trials gave stock / two on 4–11 / four on 4–11 / eight on 4–11 medians of 181 / 123 / 90 / 103.5 ms and 149 / 114 / 79 / 95 ms. Four pinned threads were fastest on both fixtures, used 0.340 and 0.285 s median CPU versus stock's 0.380 and 0.365 s, and reproduced the exact native output. No unpinned preset passed both bounds.
- [x] [serial] Build the exact Mac-only preset and verify output bytes and cadence. r[onix.britton-mac-pro.bwdif]
  - The `cpdsk920` closure adds only `/etc/mac-pro-bwdif.opts`. Existing `/etc` entries, profile and FFmpeg, kernel, initrd, firmware and boot hook match generation 99. Targeted `nixfmt` passed.
  - Twelve staged rotations gave stock / two on 4–11 / exact medians of 178 / 122 / 88.5 ms and 152.5 / 114.5 / 82 ms. Peak tuned RSS was 98.34 MiB. Both output hashes matched stock and both fixtures preserved frame count, PTS, progressive flags, geometry, chroma location, and BT.709 limited-range tags.
- [x] [serial] Switch through Clan and verify the live preset and previous EFI slot. r[onix.britton-mac-pro.bwdif]
  - `onix-deploy --backend clan` activated `6f80a242f097` as generation 100 in EFI slot 1 with no reboot or new failed units. Generation 99's profile and slot 2 payload, rescue files, storage, management and prior tools matched.
  - Twelve live rotations per arm gave stock / two on 4–11 / tuned medians of 162 / 116 / 84.5 ms and 177 / 107.5 / 79.5 ms. Median CPU was 400 → 325 ms and 370 → 300 ms; peak tuned RSS was 95.45 MiB. All output hashes and progressive frame structure checks matched staging. Transient GPU and CPU workloads and fixtures were removed.
