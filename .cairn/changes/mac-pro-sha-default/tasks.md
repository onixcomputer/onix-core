## SHA default jobs

- [x] [serial] Probe job counts under the clamp. r[onix.britton-mac-pro.sha256-batch]
  - 32 × 32 MiB, four rotations: 4 jobs 0.1 ms / 0.511 s CPU; 6 0.1; 8 0.1 / 0.509. Manifests identical. Make eight the default.
- [x] [serial] Build the exact launcher and verify identity, gates and rejections. r[onix.britton-mac-pro.sha256-batch]
  - The `jz87yhqs` closure changes only the `mac-pro-sha256sum` link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 150. Targeted `nixfmt` passed.
  - Five exact rotations on 32 × 32 MiB: installed (four jobs) 136.9 ms / 0.513 s CPU; new default 73.3 / 0.508 (0.535× wall, 0.992× CPU); `--jobs 4` 137.5 (1.004×). All digests identical.
- [ ] [serial] Switch through Clan and repeat installed defaults and rollback. r[onix.britton-mac-pro.sha256-batch]
