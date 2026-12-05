## PAR2 create threads

- [x] [serial] Confirm the light-parity thread gain and the heavy-parity limit. r[onix.britton-mac-pro.par2]
  - 5% over 512 MiB, four rotations: auto 1067.5 ms / 3.53 s CPU; four threads 937.3 / 3.34; six 1010.8 / 3.88. Digests matched.
  - 30% over 512 MiB, two rotations: auto 2446.9 / 13.55; four 3420.8 / 13.80; eight 2420.2; twelve 2299.4. Scope the injection to low numeric redundancy.
- [x] [serial] Build the exact launcher and verify create, heavy, verify and override gates. r[onix.britton-mac-pro.par2]
  - The `pipyq6af` closure changes only the `mac-pro-par2` link; other `/etc` entries, profile, kernel, initrd, firmware and boot hook matched generation 132. Targeted `nixfmt` and ShellCheck (via the launcher build) passed.
  - Two exact rotations on 256 MiB: 5% create installed 558.2 ms / 1.83 s CPU vs new 489.1 / 1.77 (0.876×), identical recovery digests. 30% create 1262.4 vs 1268.2 (1.005×), identical. Verify reports stayed correct for both, and explicit `-t2` produced identical recovery files through both launchers. Invalid operations and banks exited 64.
- [ ] [serial] Switch through Clan and repeat installed PAR2 checks and rollback. r[onix.britton-mac-pro.par2]
