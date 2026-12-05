## PAR2 clamp

- [x] [serial] Probe the floor on the create shapes. r[onix.britton-mac-pro.par2]
  - r5 with the injected `-t4`: plain 268.6 ms / 0.97 s CPU vs clamped 247.9 / 0.80 (0.923× wall, 0.828× CPU). r30 automatic: 659.4 vs 653.6 (0.991×). Clamp the preset.
  - SquashFS restores measured identically with and without the floor, so they are not part of this change.
- [x] [serial] Build the exact launcher and verify create, heavy, verify and rejection gates. r[onix.britton-mac-pro.par2]
  - The `dffp1nby` closure changes only the `mac-pro-par2` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 144. Targeted `nixfmt` and the ShellCheck build passed.
  - Five exact rotations. r5 with the injected `-t4`: installed 260.3 ms / 0.93 s CPU vs clamped 250.4 / 0.80 (0.962× wall, 0.867× CPU), digests identical. r30 automatic: 654.7 vs 656.7 (1.003×), digests identical. Verify reported success through both, and invalid operations/banks exited 64.
- [x] [serial] Switch through Clan and repeat installed PAR2 checks and rollback. r[onix.britton-mac-pro.par2]
  - `onix-deploy --backend clan` activated `b0d8f87c4827` as generation 145 in the second boot slot without a reboot or new failed units. Generation 144's profile and closure, the rescue and management assets, and both slot payloads matched; this change leaves the kernel and initrd byte-identical, and `/etc/mac-pro-par2` is the only changed readback.
  - The installed link contains one `uclampset` call. Five live rotations on the same shapes gave r5 250.7 ms / 0.81 s CPU and r30 657.0 / 3.50, matching the staged clamped arm within 10%; digests matched and verify succeeded.
