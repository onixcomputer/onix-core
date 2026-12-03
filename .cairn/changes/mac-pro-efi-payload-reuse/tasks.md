## Mac Pro EFI payload reuse

- [x] [serial] Confirm the live deployment repeats byte-identical boot image writes. r[onix.britton-mac-pro.efi-payload-reuse]
  - On generation 24, both EFI slots matched the store kernel (73,452,032 bytes) and initrd (26,145,798 bytes). Their timestamps reflected their respective Clan activations; the old hook unconditionally copies both on each new generation.
- [x] [serial] Build the new hook and exercise identical, missing, and same-size differing payloads without touching the ESP. r[onix.britton-mac-pro.efi-payload-reuse]
  - The exact built hook copied a missing initrd and replaced a same-size wrong kernel in scratch. Repeating with identical bytes preserved inode, size, and timestamps. A real copy failure exited before the continuation. The `w5ngldprm37ppc7hnc8vh22jbax7z2hn` closure retained the kernel, initrd, firmware, system commands, management units, and NVMe read-ahead.
- [ ] [serial] Switch via Clan from main and verify boot recovery and avoided EFI payload writes. r[onix.britton-mac-pro.efi-payload-reuse]
