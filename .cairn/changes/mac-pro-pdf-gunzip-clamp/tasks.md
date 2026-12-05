## PDF and gunzip clamp

- [x] [serial] Probe the floor on both presets. r[onix.britton-mac-pro.pdf-gunzip-clamp]
  - PDF: 0.6 → 0.5 ms (0.925×), CPU 4.55 → 4.38. Gunzip: 0.3 → 0.3 ms (0.901×), CPU 0.94 → 0.56.
- [x] [serial] Build the exact launchers and verify page identity, digests, gates and rejections. r[onix.britton-mac-pro.pdf-gunzip-clamp]
  - The `7qmyhz24` closure changes only the two preset links; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 146. Targeted `nixfmt` and `bash -n` passed.
  - Three exact rotations. PDF: installed 579.4 ms / 4.53 s CPU vs clamped 544.8 / 4.37 (0.940×), page fingerprint and total bytes identical (6916864). Gunzip: 208.8 / 0.59 vs 201.3 / 0.36 (0.964× wall, 0.604× CPU), restored digest correct on every run.
- [x] [serial] Switch through Clan and repeat installed clamp checks and rollback. r[onix.britton-mac-pro.pdf-gunzip-clamp]
  - `onix-deploy --backend clan` activated `8483ed7f0ff8` as generation 147 in the second boot slot without a reboot or new failed units. Generation 146's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and the two preset links are the only changed readbacks.
  - Installed links carry the clamps (two `uclamp` references in the PDF wrapper, one in gunzip). Live PDF 547.6 ms with the same page fingerprint and bytes as staging; live gunzip 198.7 ms / 0.36 s CPU with correct digests. Timings match the staged clamped arms within 12%.
