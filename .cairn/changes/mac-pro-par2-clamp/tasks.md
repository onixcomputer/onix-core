## PAR2 clamp

- [x] [serial] Probe the floor on the create shapes. r[onix.britton-mac-pro.par2]
  - r5 with the injected `-t4`: plain 268.6 ms / 0.97 s CPU vs clamped 247.9 / 0.80 (0.923× wall, 0.828× CPU). r30 automatic: 659.4 vs 653.6 (0.991×). Clamp the preset.
  - SquashFS restores measured identically with and without the floor, so they are not part of this change.
- [x] [serial] Build the exact launcher and verify create, heavy, verify and rejection gates. r[onix.britton-mac-pro.par2]
  - The `dffp1nby` closure changes only the `mac-pro-par2` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 144. Targeted `nixfmt` and the ShellCheck build passed.
  - Five exact rotations. r5 with the injected `-t4`: installed 260.3 ms / 0.93 s CPU vs clamped 250.4 / 0.80 (0.962× wall, 0.867× CPU), digests identical. r30 automatic: 654.7 vs 656.7 (1.003×), digests identical. Verify reported success through both, and invalid operations/banks exited 64.
- [ ] [serial] Switch through Clan and repeat installed PAR2 checks and rollback. r[onix.britton-mac-pro.par2]
