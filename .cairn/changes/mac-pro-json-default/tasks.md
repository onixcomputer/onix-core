## JSON default lanes

- [x] [serial] Probe lane counts under the clamp. r[onix.britton-mac-pro.json-batch]
  - 72 × 5,000 items, five rotations: lanes 3 0.1 ms / 0.218 s CPU; 6 0.0; 8 0.0 / 0.226. Outputs identical (2438 bytes). Make eight the default.
- [x] [serial] Build the exact launcher and verify identity, gates and rejections. r[onix.britton-mac-pro.json-batch]
  - The `ivgs906r` closure changes only the `mac-pro-json-batch` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 148. Targeted `nixfmt` and the ShellCheck build passed.
  - Five exact rotations: installed (three lanes) 77.2 ms / 0.218 s CPU; new default 40.0 / 0.226 (0.519× wall, 1.037× CPU); `--lanes 3` 76.7 (0.994×). All three digests identical.
- [x] [serial] Switch through Clan and repeat installed defaults and rollback. r[onix.britton-mac-pro.json-batch]
  - `onix-deploy --backend clan` activated `856fcf7fd638` as generation 149 in the second boot slot without a reboot or new failed units. Generation 148's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-json-batch` is the only changed readback.
  - Live default runs 37.5 ms / 0.227 s CPU; the explicit `--lanes 3` control 77.3 / 0.218. All digests identical.
