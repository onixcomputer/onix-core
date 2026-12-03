## Mac Pro Vulkan Spline36 upscale

- [x] [serial] Measure the physical GPU against 1080p and 720p CPU baselines. r[onix.britton-mac-pro.vulkan-upscale]
  - Two pairs per fixture gave 1.501 → 0.790 CPU seconds and 1.148 → 0.587 CPU seconds. GPU medians were 101.0 and 135.6 fps. Minimum per-plane PSNR across all frames was 48.61 and 47.79 dB. GPU elapsed time was higher, so the preset is opt-in for CPU headroom.
- [x] [serial] Build and qualify the exact Mac-only preset, physical renderer, outputs, and CPU budget. r[onix.britton-mac-pro.vulkan-upscale]
  - An eight-thread GPU invocation missed the 35% CPU gate on motion (34.3%). With one filter thread and builtin sampling enabled, four pairs gave 1.462 → 0.749 and 1.294 → 0.651 CPU seconds, with medians of 104.8 and 128.4 fps and every run above cadence. Output hashes matched the screen. Minimum per-plane PSNR was 48.61 / 47.79 dB and peak process RSS was 190.55 MiB. Format, color, cadence and physical GPU readbacks passed.
  - The `4cng8kq3` toplevel adds only `/etc/ffmpeg-asahi/upscale-2160p.filter`. Existing commands, kernel, initrd, boot hook, firmware, management and runtime units match generation 69. Targeted `nixfmt` passed.
- [ ] [serial] Activate through Clan and verify installed performance and retained rollback. r[onix.britton-mac-pro.vulkan-upscale]
