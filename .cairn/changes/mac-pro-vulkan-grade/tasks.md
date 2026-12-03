## Mac Pro Vulkan SDR color grading

- [x] [serial] Measure physical Vulkan against software across both color grades. r[onix.britton-mac-pro.vulkan-grade]
  - The separate FFV1 trial missed the memory or elapsed gate and stays out. RGB-frame GPU grading exceeded the 4K memory cap. A native-domain YUV LUT used the wrong color domain, and the bilinear RGB-domain variant missed the chroma fidelity gate.
  - Matched Spline36 chroma and the RGB-domain LUT on native YUV passed. Cheaper software → physical GPU CPU medians were 1.876 → 0.372 and 4.636 → 0.910 s. GPU medians were 117.7 and 54.5 fps, minimum plane PSNR was 55.78 / 50.42 dB, and peak process RSS was 302.4 MiB.
- [x] [serial] Build the exact Mac-only generation and qualify the literal filter. r[onix.britton-mac-pro.vulkan-grade]
  - Four rotated runs measured 2.010 → 0.348 s and 4.718 → 0.886 s process CPU against the cheaper software arm. Medians were 130.6 and 55.1 fps, all runs exceeded cadence, minimum plane PSNR matched the screen, and peak process RSS was 302.72 MiB. Both preset and fixture hashes and existing color and format checks passed.
  - The `rcc42ly8` toplevel adds only `/etc/ffmpeg-asahi/vulkan-grade.filter`. Profile commands, kernel, initrd, boot hook, firmware, systemd units and management inputs match generation 71. Targeted formatting and guard syntax checks passed.
- [ ] [serial] Activate through Clan and verify installed performance, fidelity and rollback. r[onix.britton-mac-pro.vulkan-grade]
