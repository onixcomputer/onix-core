## AV1 clamp

- [x] [serial] Probe the floor on the single and paired shapes. r[onix.britton-mac-pro.av1]
  - 1080p8 single: plain 0.9 ms / 4.18 s CPU vs clamped 0.8 / 4.04 (0.936×). 4K10: 2.1 / 9.40 vs 1.9 / 8.83 (0.907×). Sizes identical.
  - Pair: 0.8 vs 0.8 (0.983×), no meaningful gain; leave the pair unchanged and clamp only the single launcher.
- [x] [serial] Build the exact launcher and verify both depths and gates. r[onix.britton-mac-pro.av1]
  - The `14nvims3` closure changes only the `mac-pro-av1` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 142. Targeted `nixfmt` and the ShellCheck build passed.
  - Three exact rotations. 1080p8: installed 833.4 ms / 4.18 s CPU vs clamped 806.4 / 4.05 (0.968×). 4K10: 2101.6 / 9.48 vs 1856.5 / 8.84 (0.883×). Sizes and PSNR matched in both pairs.
- [x] [serial] Switch through Clan and repeat installed clamp checks and rollback. r[onix.britton-mac-pro.av1]
  - `onix-deploy --backend clan` activated `9593ea75af73` as generation 143 in the second boot slot without a reboot or new failed units. Generation 142's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-av1` is the only changed readback.
  - The installed link contains one `uclampset` call, and both live arms show the clamped shape: 1080p8 802.8 ms and 4K10 1861.9 ms, within 10% of the staged clamped arms (806.4 and 1856.5 ms) and matching their sizes and PSNR.
