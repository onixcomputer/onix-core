## Mac Pro Vulkan SDR debanding

- [x] [serial] Screen available GPU filters against matched CPU processing. r[onix.britton-mac-pro.vulkan-deband]
  - Cold GPU BWDIF took 673 ms versus 104 ms for software on 48 interlaced 1080i frames. Both produced 96 progressive frames; do not select this path.
  - On two matched 64-frame 4K SDR pairs, CPU debanding used 589.574 ms elapsed and 3.359 s CPU at the median. GPU debanding used 1,034.302 ms elapsed and 1.330 s CPU: 60.4% less CPU at 61.9 fps. Luma PSNR against clean frames was 43.179 dB for the banded input, 44.929 dB for CPU output, and 45.138 dB for GPU output. Select the preset for CPU headroom, not minimum elapsed time.
- [x] [serial] Build and qualify the exact Mac-only preset with physical GPU, timing, color and fidelity checks. r[onix.britton-mac-pro.vulkan-deband]
  - The `rlxm9rwd` closure adds the SDR filter under `/etc/ffmpeg-asahi`. Profile commands, the HDR filter, kernel, initrd, firmware, EFI hook, mounts, queue and slice settings, and management inputs matched generation 51. Targeted `nixfmt` and the system build passed.
  - Four rotated 96-frame pairs gave 727.915 → 1,450.522 ms elapsed and 4.439 → 1.873 s CPU, down 57.8%. GPU median throughput was 66.2 fps and every run exceeded 65 fps. The unprivileged proof used the physical Apple GPU with only the existing render node allowed. Geometry, cadence, full frame counts, and BT.709 limited-range tags matched. Luma PSNR was 43.179 → 45.138 dB against the clean reference, versus 44.929 dB for CPU debanding. No new matching GPU faults appeared.
- [ ] [serial] Activate through Clan from main and repeat the live checks with the retained EFI payload. r[onix.britton-mac-pro.vulkan-deband]
