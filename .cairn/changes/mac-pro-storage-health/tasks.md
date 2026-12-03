## Mac Pro storage-health snapshot

- [x] [serial] Verify that the pinned NVMe reader can query the root Apple controller and cross-check with ext4 and hwmon. r[onix.britton-mac-pro.storage-health]
  - Generation 17 returned controller-wide SMART from the internal Apple NVMe. The composite temperature was 293 K (19.85 °C in hwmon), critical warning and media errors were zero, and the mounted ext4 root recorded zero errors.
- [x] [serial] Prebuild the exact Mac-only system, prove the packaged command on the live hardware, and compare boot and service inputs. r[onix.britton-mac-pro.storage-health]
  - The built command matched direct SMART, hwmon, and ext4 reads on generation 17 and rejected both an argument and an unprivileged caller. Temporary proof bytes were removed. The candidate retained the kernel, initrd, firmware, storage tuning, media packages, and management inputs.
- [ ] [serial] Switch through Clan from main and verify the installed report, management path, and previous boot slot. r[onix.britton-mac-pro.storage-health]
