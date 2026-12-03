## Mac Pro storage-health snapshot

- [x] [serial] Verify that the pinned NVMe reader can query the root Apple controller and cross-check with ext4 and hwmon. r[onix.britton-mac-pro.storage-health]
  - Generation 17 returned controller-wide SMART from the internal Apple NVMe. The composite temperature was 293 K (19.85 °C in hwmon), critical warning and media errors were zero, and the mounted ext4 root recorded zero errors.
- [x] [serial] Prebuild the exact Mac-only system, prove the packaged command on the live hardware, and compare boot and service inputs. r[onix.britton-mac-pro.storage-health]
  - The built command matched direct SMART, hwmon, and ext4 reads on generation 17 and rejected both an argument and an unprivileged caller. Temporary proof bytes were removed. The candidate retained the kernel, initrd, firmware, storage tuning, media packages, and management inputs.
- [x] [serial] Switch through Clan from main and verify the installed report, management path, and previous boot slot. r[onix.britton-mac-pro.storage-health]
  - `onix-deploy --backend clan` activated generation 18 from `48979c33f981` in slot 1 without reboot or new failed units. Pinned SSH, USB and Wi-Fi routes, read-ahead, rescue files, and generation 17's slot 2 payload matched the baseline.
  - The installed utility matched fresh controller and filesystem reads. It reported 293 K, 100% available spare, zero critical warning, zero media errors, zero NVMe error-log entries, and zero ext4 errors. No matching storage faults appeared and the temporary proof directory was absent.
