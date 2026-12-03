## Mac Pro indexed XZ

- [x] [serial] Qualify selective restores from a real archive on the performance cores. r[onix.britton-mac-pro.indexed-xz]
  - A 137,113,600-byte tar produced a 25,048,868-byte indexed XZ archive. Over four rotated runs per arm, stock xz with four threads versus indexed extraction took 323.950 → 120.228 ms for systemctl and 325.532 → 31.799 ms for FFmpeg. Both outputs matched their pinned originals. The full pixz round trip matched bytes; stock xz and tar listed every original member.
- [x] [serial] Build the exact Mac-only generation and compare profile, boot and management inputs. r[onix.britton-mac-pro.indexed-xz]
  - The `aqngb8zx7ac17zad9vavdcsl5gwk84yn` closure adds only the command link to the tested AArch64 pixz 1.0.7. Other command links, including xz and tar, remain unchanged. Kernel, initrd, firmware, EFI hook, mounts, Nix settings, resource slices and management inputs matched generation 37. `nixfmt` passed.
- [ ] [serial] Switch through Clan from main and verify the installed command and retained recovery slot. r[onix.britton-mac-pro.indexed-xz]
