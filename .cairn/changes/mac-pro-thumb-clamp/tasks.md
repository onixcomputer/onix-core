## Thumbnail clamp

- [x] [serial] Probe the floor on the thumbnail command. r[onix.britton-mac-pro.thumb-clamp]
  - 24MP JPEG, five rotations: plain 0.1 ms / 0.126 s CPU vs clamped 0.1 / 0.083 (0.663×), digests identical.
- [x] [serial] Build the exact launcher and verify output identity, gates and rejections. r[onix.britton-mac-pro.thumb-clamp]
  - The `jjsnqhnb` closure changes only the `mac-pro-jpeg-thumbnail` link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 149. Targeted `nixfmt` and the ShellCheck build passed.
  - Five exact rotations on a 24MP JPEG: installed 129.8 ms / 0.134 s CPU vs clamped 82.5 / 0.083 (0.635× wall, 0.624× CPU), output digest identical. Missing argument exited 64 and a missing file 66.
- [ ] [serial] Switch through Clan and repeat installed thumbnail checks and rollback. r[onix.britton-mac-pro.thumb-clamp]
