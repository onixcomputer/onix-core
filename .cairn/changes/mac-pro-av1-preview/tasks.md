## Mac Pro AV1 preview

- [x] [serial] Screen native ARM64 AV1 encoding at comparable output size. r[onix.britton-mac-pro.av1-preview]
  - For 120 noisy 1080p frames, libaom speed 6 took 27.731 s (2,369,592 bytes; SSIM 0.930725). SVT-AV1 preset 6, CRF 36 and parallelism level 4 took 1.426 s (2,371,912 bytes; SSIM 0.929393). Faster SVT presets at matching size had lower SSIM.
- [x] [serial] Build the exact Mac-only generation and qualify the staged mode with the Apple hardware decoder and GPU filter. r[onix.britton-mac-pro.av1-preview]
  - CRF 36 missed the HDR size margin (+11.36%); CRF 37 cleared all three gates. On the synthetic 120-frame 4K VP9 SDR and HEVC HDR10 clips, median end-to-end times were 50.527 → 10.683 s and 42.931 → 4.331 s. The AV1 outputs were 17.39% and 2.44% smaller. The absolute SSIM differences were −0.000992 and −0.001010.
  - The `931g9bfrv8gq3mf66bldl45d3n95mr6v` closure changed only the AVD launcher among profile commands. Shell checks passed. Kernel, initrd, firmware, EFI hook, HDR filter, resource slices, storage and management inputs matched generation 34. Both paths used Apple VA-API decode and Honeykrisp; SVT selected native NEON. Stock FFmpeg decoded all 120 frames per output as 1080p BT.709. The exact staged mode rejected missing inputs, the raw path supplied the reference, and the H.264 preset matched its raw invocation's frame digests.
- [ ] [serial] Switch through Clan from main; verify the installed mode, legacy paths, management and rollback payload. r[onix.britton-mac-pro.av1-preview]
