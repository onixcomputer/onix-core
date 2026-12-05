## Encoder clamp

- [x] [serial] Probe the floor on H.264 and AVIF shapes. r[onix.britton-mac-pro.encoder-clamp]
  - x264 1080p8: 0.3 ms / 1.39 s CPU vs 0.2 / 1.36 (0.920×).
  - AVIF 4K10 single: 0.8 / 2.42 vs 0.8 / 2.24 (0.952×). Pair: 0.9 / 4.81 vs 0.8 / 4.50 (0.930×). Sizes matched.
- [x] [serial] Build the exact launchers and verify bytes, gates and rejections. r[onix.britton-mac-pro.encoder-clamp]
  - The `9z2yyciz` closure changes only the three encoder links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 143. Targeted `nixfmt` and the ShellCheck builds passed.
  - Three exact rotations (two for the pair). x264: installed 266.6 ms / 1.38 s CPU vs clamped 240.3 / 1.35 (0.901×), sizes and PSNR equal. AVIF single: 855.0 / 2.36 vs 794.7 / 2.24 (0.930×), digest equal. AVIF pair: 879.5 / 4.82 vs 800.5 / 4.50 (0.910×), sizes equal.
- [x] [serial] Switch through Clan and repeat installed clamp checks and rollback. r[onix.britton-mac-pro.encoder-clamp]
  - `onix-deploy --backend clan` activated `c005f36bef79` as generation 144 in the first boot slot without a reboot or new failed units. Generation 143's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the three encoder links are the only changed readbacks.
  - Each installed link contains one `uclampset` call, and live arms show the clamped shape: x264 247.1 ms, AVIF single 798.8 ms, AVIF pair 800.3 ms, each within 10% of its staged clamped arm, with sizes and digests matching.
