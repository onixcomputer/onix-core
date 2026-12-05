# Tasks

## 1. Ship the measured wide mode

- [x] [serial] Add `--bank wide`, build, and verify quality, size and wall time. r[onix.britton-mac-pro.x264]
  - The `n66jh6q1` closure changes only the x264 launcher; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 162. `bash -n`/ShellCheck passed.
  - Three exact rotations per fixture: 1080p 779 → 484 ms (0.621×), size +1.57%, PSNR 42.707; 4K 1058 → 657 ms (0.621×), size +2.92%, PSNR 42.576.
- [ ] [serial] Deploy generation 163 through Clan and verify live plus rollback.

## Verification

- [x] Exact pair on the 1080p and 4K fixtures: wide wall at most 0.75x, size within 3%, PSNR no lower than the banked arm.
