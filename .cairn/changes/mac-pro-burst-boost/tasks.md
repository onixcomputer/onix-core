## Mac Pro burst CPU boost

- [x] [serial] Compare per-task floors on both selected performance cores. r[onix.britton-mac-pro.burst-boost]
  - At floors 0, 512, 768, and 1024, medians were 7.820, 6.939, 5.244, and 4.148 ms on CPU 8; on CPU 20 they were 7.789, 6.938, 5.224, and 4.141 ms. Floor 768 was the lowest that met the gate. At 768, p95 fell from 18.699 to 5.568 ms and from 18.910 to 5.314 ms, respectively. All hashes matched.
- [x] [serial] Build the exact Mac-only closure and check existing boot, management, and CPU policy inputs. r[onix.britton-mac-pro.burst-boost]
  - The `v3c2zkgprlhhqgbdyawcav43gyli6j16` closure adds one command. Existing profile commands, kernel, initrd, firmware, EFI hook, SSH and Tailscale units, and all resource slices matched generation 27. `nixfmt` and the shell derivation checks passed.
  - The staged launcher preserved an unprivileged UID, CPU affinity, a pre-existing clamp ceiling of 900, literal arguments, and exit status 42. With that exact build, medians were 6.233 → 5.284 ms and 7.866 → 5.281 ms on CPUs 8 and 20; p95 fell on both cores. All hashes matched.
- [ ] [serial] Switch through Clan from main; verify the installed hint, paired performance, and boot recovery. r[onix.britton-mac-pro.burst-boost]
