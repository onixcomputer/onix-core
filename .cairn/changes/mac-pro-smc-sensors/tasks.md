# Tasks

## 1. Discover the SMC key space

- [x] [serial] Build a key-dump module against the running kernel and enumerate the SMC keys. r[onix.britton-mac-pro.smc-sensors]
  - `smc_dump` loaded after matching the exact source/config/patches and enabling `pahole` (BTF) — without BTF the module failed with a 64-byte `struct module` mismatch. It enumerated 2,536 keys and read the numeric ones.

## 2. Expose the fans

- [~] [serial] Add `fan-F0Ac`/`fan-F1Ac` nodes with their min/max/target keys to the J180d `hwmon` node, rebuild, deploy, and verify. r[onix.britton-mac-pro.smc-sensors]
  - Patch written and DTB-validated; the kernel rebuild for the deployment is in progress.

## 3. Map temperatures

- [ ] [serial] Map the `T*` keys to physical locations and add the qualified subset. r[onix.britton-mac-pro.smc-sensors]
