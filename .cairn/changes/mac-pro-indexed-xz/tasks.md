## Mac Pro indexed XZ

- [x] [serial] Qualify selective restores from a real archive on the performance cores. r[onix.britton-mac-pro.indexed-xz]
  - A 137,113,600-byte tar produced a 25,048,868-byte indexed XZ archive. Over four rotated runs per arm, stock xz with four threads versus indexed extraction took 323.950 → 120.228 ms for systemctl and 325.532 → 31.799 ms for FFmpeg. Both outputs matched their pinned originals. The full pixz round trip matched bytes; stock xz and tar listed every original member.
- [x] [serial] Build the exact Mac-only generation and compare profile, boot and management inputs. r[onix.britton-mac-pro.indexed-xz]
  - The `aqngb8zx7ac17zad9vavdcsl5gwk84yn` closure adds only the command link to the tested AArch64 pixz 1.0.7. Other command links, including xz and tar, remain unchanged. Kernel, initrd, firmware, EFI hook, mounts, Nix settings, resource slices and management inputs matched generation 37. `nixfmt` passed.
- [x] [serial] Switch through Clan from main and verify the installed command and retained recovery slot. r[onix.britton-mac-pro.indexed-xz]
  - `onix-deploy --backend clan` activated generation 38 from `d38e171ab2` in EFI slot 1. Canonical Cairn validation and all three gates passed. Boot ID and both EFI payloads, generation 37's slot 2 rollback, pinned management, storage health and runtime policies matched the baseline. No units failed.
  - The installed pixz matched the qualified AArch64 binary. Four rotated runs per arm measured 318.866 → 106.208 ms for systemctl (3.00×) and 331.186 → 29.594 ms for FFmpeg (11.19×). Archive size and all member digests matched staging; the full pixz restore compared byte-for-byte, stock xz and tar listed every member, and temporary archives were removed.
