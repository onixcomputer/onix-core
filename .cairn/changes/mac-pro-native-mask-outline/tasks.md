## Mac Pro native grayscale mask outlines

- [x] [serial] Compare exact CPU mask outlines and select the worker budget. r[onix.britton-mac-pro.native-mask-outline]
  - All three native worker counts matched the split reference. Four workers matched eight-worker latency and reduced the 4K peak RSS versus two (312.78 → 243.73 MiB). Three rotated control → four-worker medians were 420 → 71 ms at 1080p and 910 → 139 ms at 4K; process CPU was 2.57 → 0.24 and 6.04 → 0.54 s.
- [x] [serial] Build the exact Mac-only graph and verify output, timing and unchanged runtime inputs. r[onix.britton-mac-pro.native-mask-outline]
  - Targeted `nixfmt` passed. The `wpchvq3d` closure adds only the outline graph. The existing opening graph, FFmpeg profile, kernel, initrd, firmware, boot hook and other `/etc` entries match generation 92.
  - Six staged rotations produced 419.5 → 71.5 and 912.5 → 147 ms elapsed and 2.54 → 0.24 and 6.06 → 0.565 s of process CPU. The exact graph matched every sample, including the independent 17×11 reference, and preserved all five irregular timestamps.
- [x] [serial] Deploy from main through Clan and verify the installed graph and previous slot. r[onix.britton-mac-pro.native-mask-outline]
  - `onix-deploy --backend clan` activated `57ffd776689a` as generation 93 in EFI slot 2 without a reboot or new failed units. Generation 92's system profile and slot 1 payload, rescue assets, storage, management and prior filter paths matched.
  - Six installed rotations measured 425 → 73.5 and 922.5 → 145.5 ms elapsed, 2.565 → 0.24 and 6.07 → 0.56 s of CPU, and 84.69 → 115.09 and 201.70 → 273.16 MiB peak RSS. All samples, frame counts, independently calculated edge values and irregular timestamps matched; temporary fixtures and transient units were removed.
