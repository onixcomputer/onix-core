## Mac Pro native grayscale mask opening

- [x] [serial] Select a sample-exact mask path and worker budget at 1080p and 4K. r[onix.britton-mac-pro.native-mask-open]
  - The physical OpenCL path matched samples but missed 1080p60 and 4K30 (57.3 and 15.5 median fps). It is not deployed.
  - The four-worker native graph matched both references. Three rotated control → native medians were 408 → 68 ms (120 binary 1080p frames) and 907 → 133 ms (72 soft 4K frames); CPU was 2.51 → 0.22 and 5.94 → 0.47 s. Four workers qualified with less peak RSS and a better tail than two, and matched eight-worker latency.
- [x] [serial] Build the exact Mac-only graph and prove samples, timestamps and runtime inputs. r[onix.britton-mac-pro.native-mask-open]
  - Targeted `nixfmt` passed. The `ddh63k14` closure adds only the new graph; the FFmpeg profile, kernel, initrd, firmware, boot hook and all other `/etc` assets match generation 91.
  - Six staged rotations gave elapsed medians of 410.5 → 68.5 and 895 → 137 ms, with CPU times of 2.525 → 0.23 and 5.915 → 0.50 s. The exact file-loaded graph matched all reference frames, independent 17×11 edge samples and the five irregular presentation timestamps.
- [x] [serial] Switch from main through Clan and repeat with the installed graph and previous EFI payload. r[onix.britton-mac-pro.native-mask-open]
  - `onix-deploy --backend clan` activated `5b4e5eda8e06` as generation 92 in EFI slot 1, with the same boot ID and no failed units. Generation 91's profile and slot 2 payload, rescue files, pinned management, storage and prior tools matched.
  - Six installed rotations gave median elapsed 411.5 → 69.5 and 877.5 → 133 ms; process CPU was 2.505 → 0.215 and 5.91 → 0.47 s. Peak RSS was 78.92 → 114.63 and 177.36 → 241.56 MiB. Every frame matched staging, the independent odd-size edge samples and five nonzero irregular timestamps matched, and all temporary fixtures and services were removed.
