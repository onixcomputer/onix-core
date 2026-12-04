## Mac Pro bounded Zstandard deltas

- [x] [serial] Compare related release deltas on the running Mac Pro. r[onix.britton-mac-pro.zstd-delta]
  - All four delta arms passed. Level 3 with one compression worker produced the smallest frames: 14,349,908 → 4,461,896 bytes (release) and 14,549,947 → 3,090,872 bytes (variant). Three pack medians were 66 → 107 and 66 → 98 ms; restores were 37 → 29 and 38 → 27 ms. Peak selected RSS was 62.3 MiB. Both fixtures restored exactly; wrong bases and truncation failed.
- [x] [serial] Build and qualify the exact Mac-only presets and unchanged boot and runtime inputs. r[onix.britton-mac-pro.zstd-delta]
  - The `rn8s6s41` closure adds only the two `/etc` option files. Profile commands (including Zstandard), kernel, initrd, firmware, boot hook and all prior `/etc` settings match generation 87. Targeted `nixfmt` passed.
  - Six staged rotations matched both selected frame digests and recovered every byte. Pack medians were 65.5 → 107 and 66.5 → 99 ms; restore medians were 37 → 29 and 37.5 → 27 ms. The decoder rejected the unrelated base and truncation, and the documented SHA-256 checks accepted the exact base and target and rejected the wrong base.
- [ ] [serial] Switch from main through Clan and verify installed restores and the previous EFI payload. r[onix.britton-mac-pro.zstd-delta]
