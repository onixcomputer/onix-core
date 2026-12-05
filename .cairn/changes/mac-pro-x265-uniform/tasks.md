## Uniform x265 threads

- [x] [serial] Re-probe thread shapes under the clamp. r[onix.britton-mac-pro.x265] r[onix.britton-mac-pro.x265-pair]
  - 1080p8: pools4 0.9 ms vs t8 0.7 (0.738×). 1080p10: 0.6 vs 0.5 (0.788×). 1200p8: 0.7 vs 0.5 (0.754×). 1440p8 and 4K10 unchanged at t8; t12 ties. Sizes differ by one byte. Remove the height branch.
- [x] [serial] Build the exact launchers and verify small, large and paired gates. r[onix.britton-mac-pro.x265] r[onix.britton-mac-pro.x265-pair]
  - The `mvi6ls0d` closure changes only the two x265 links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 147. Targeted `nixfmt` and the ShellCheck builds passed.
  - Two exact rotations per layout. 1080p8: 937.3 → 698.0 ms (0.745×). 1080p10: 646.0 → 497.7 (0.770×). 1200p8: 710.5 → 518.3 (0.729×). 1440p8: 719.0 → 700.2 (0.974×). 4K10: 878.8 → 862.4 (0.981×). Sizes differ by one byte at small frames and match exactly above 1440p; PSNR matches throughout.
  - Pair: 720.6 → 650.2 ms (0.902×), per-file sizes one byte larger, PSNR equal, RSS 638 → 906 MiB.
- [x] [serial] Switch through Clan and repeat installed render checks and rollback. r[onix.britton-mac-pro.x265]
  - `onix-deploy --backend clan` activated `b73cf659a8c3` as generation 148 in the first boot slot without a reboot or new failed units. Generation 147's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the two x265 links are the only changed readbacks.
  - Neither installed launcher mentions a frame-thread pool or height message (grep count 0). Live arms show the uniform shape: 1080p8 691.5 ms and 1200p8 517.6 ms, both within 12% of the staged uniforms and matching sizes and PSNR.
