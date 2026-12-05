## Banked x265 clamp

- [x] [serial] Probe the floor on the launcher's own shapes. r[onix.britton-mac-pro.x265] r[onix.britton-mac-pro.x265-pair]
  - 1080p8: plain 0.8 ms / 5.31 s CPU vs clamped 0.6 / 4.43 (0.845× wall), identical 1005009 bytes.
  - 1440p8: 1.1 / 11.47 vs 0.7 / 8.57 (0.633×), identical 1643080 bytes. Apply the floor in both launchers.
- [x] [serial] Build the exact launchers and verify single and paired gates. r[onix.britton-mac-pro.x265] r[onix.britton-mac-pro.x265-pair]
  - The `pnb616xp` closure changes only the two x265 links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 141. Targeted `nixfmt` and the ShellCheck builds passed.
  - Three exact rotations per single layout. 1080p8: installed 868.6 ms / 5.38 s CPU vs clamped 664.6 / 4.45 (0.765×). 1440p8: 1105.0 / 11.42 vs 706.3 / 8.54 (0.639×). 1080p10: 821.3 vs 639.3 (0.778×). Sizes and PSNR matched in every pair.
  - Two pair rotations: unclamped pair 817.0 ms / 10.25 s CPU vs clamped 711.4 / 9.26 (0.871×), per-file sizes and PSNR identical.
- [x] [serial] Switch through Clan and repeat installed clamp checks and rollback. r[onix.britton-mac-pro.x265]
  - `onix-deploy --backend clan` activated `b7f09008de31` as generation 142 in the first boot slot without a reboot or new failed units. Generation 141's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the two x265 links are the only changed readbacks.
  - The installed links contain one `uclampset` call each, and both live arms show the clamped shape: single 1080p8 662.4 / 664.3 ms and pair 737.9 / 722.8 ms, within 10% of the staged clamped arms (664.6 and 711.4 ms) and well below their unclamped controls. Sizes and PSNR matched.
