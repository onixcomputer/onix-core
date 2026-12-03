## Mac Pro RAM build scratch

- [x] [serial] Qualify an explicit daemon build-dir override and measure the bounded tmpfs. r[onix.britton-mac-pro.ram-build-scratch]
  - Actual Nix daemon builds reported ext4 by default and tmpfs when requested. Four counterbalanced six-derivation batches per arm measured 1.543 → 0.791 s median (48.7% less) for extracting and copying a 12,288-file tree per derivation. Every tree digest matched; the temporary mount and fixtures were removed.
- [x] [serial] Build the Mac-only mount policy and compare boot, Nix and management inputs. r[onix.britton-mac-pro.ram-build-scratch]
  - The `y08y9znk8rdzni2c60h471g4q7k76vky` closure adds only the optional `/run/mac-pro-ram-builds` fstab entry. Root and EFI mounts, packages, Nix configuration and daemon unit, kernel, initrd, firmware, EFI hook, resource slices and pinned management units matched generation 32. `nixfmt` passed.
- [ ] [serial] Switch through Clan from main; confirm the installed RAM path and unchanged default through real builds. r[onix.britton-mac-pro.ram-build-scratch]
