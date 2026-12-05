## Thumbnail clamp

- [x] [serial] Probe the floor on the thumbnail command. r[onix.britton-mac-pro.thumb-clamp]
  - 24MP JPEG, five rotations: plain 0.1 ms / 0.126 s CPU vs clamped 0.1 / 0.083 (0.663×), digests identical.
- [x] [serial] Build the exact launcher and verify output identity, gates and rejections. r[onix.britton-mac-pro.thumb-clamp]
  - The `jjsnqhnb` closure changes only the `mac-pro-jpeg-thumbnail` link; other profile and `/etc` entries, kernel, initrd, firmware and boot hook matched generation 149. Targeted `nixfmt` and the ShellCheck build passed.
  - Five exact rotations on a 24MP JPEG: installed 129.8 ms / 0.134 s CPU vs clamped 82.5 / 0.083 (0.635× wall, 0.624× CPU), output digest identical. Missing argument exited 64 and a missing file 66.
- [x] [serial] Switch through Clan and repeat installed thumbnail checks and rollback. r[onix.britton-mac-pro.thumb-clamp]
  - `onix-deploy --backend clan` activated `c6457034b925` as generation 150 in the first boot slot without a reboot or new failed units. Generation 149's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the profile thumbnail link is the only changed readback.
  - Five live rotations: 82.6 ms / 0.084 s CPU, matching the staged clamped arm (82.5 / 0.083) and below the staged unclamped control (129.8 ms). Output digests identical; rejection codes matched.
