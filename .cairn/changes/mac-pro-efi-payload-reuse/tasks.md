## Mac Pro EFI payload reuse

- [x] [serial] Confirm the live deployment repeats byte-identical boot image writes. r[onix.britton-mac-pro.efi-payload-reuse]
  - On generation 24, both EFI slots matched the store kernel (73,452,032 bytes) and initrd (26,145,798 bytes). Their timestamps reflected their respective Clan activations; the old hook unconditionally copies both on each new generation.
- [x] [serial] Build the new hook and exercise identical, missing, and same-size differing payloads without touching the ESP. r[onix.britton-mac-pro.efi-payload-reuse]
  - The exact built hook copied a missing initrd and replaced a same-size wrong kernel in scratch. Repeating with identical bytes preserved inode, size, and timestamps. A real copy failure exited before the continuation. The `w5ngldprm37ppc7hnc8vh22jbax7z2hn` closure retained the kernel, initrd, firmware, system commands, management units, and NVMe read-ahead.
- [x] [serial] Switch via Clan from main and verify boot recovery and avoided EFI payload writes. r[onix.britton-mac-pro.efi-payload-reuse]
  - `onix-deploy --backend clan` activated generation 25 from `46b371fc92` and registered EFI slot 2 without rebooting. The running profile and selected slot matched the exact candidate. Both slots kept the same image sizes, inodes, and modification times. Generation 24's slot 1 bytes and the rescue and loader hashes were unchanged.
  - The EFI partition's 512-byte sector counter advanced by 112 sectors (57,344 bytes) during activation; neither of the two existing images was recopied. Pinned SSH, default and backup routes, boot ID, storage health, and NVMe read-ahead passed. No new systemd units failed. Canonical Cairn validation and all three gates passed.
