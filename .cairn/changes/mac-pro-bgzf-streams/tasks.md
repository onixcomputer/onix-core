## Mac Pro BGZF streams

- [x] [serial] Compare bounded native packing and range reads on the running Mac Pro. r[onix.britton-mac-pro.bgzf-streams]
  - Four workers at level 3 were the smallest tested level-3 budget that passed. Three rotated archive-plus-index medians were 936 → 478 ms for library slices and 477 → 308 ms for mixed records. The three-range medians were 57 → 16 and 27 → 10 ms. The new archives were slightly smaller than the smallest controls; both full and partial reads matched. Level 1 inflated the library archive relative to level 3, and level 6 did not materially help these fixtures.
- [x] [serial] Build the exact Mac-only generation and verify the preset, compatibility, and unchanged runtime inputs. r[onix.britton-mac-pro.bgzf-streams]
  - The `ad6n5r8w` closure adds only `/etc/mac-pro-bgzip` and `/etc/mac-pro-bgzf-pack.opts`. Targeted `nixfmt` passed. The profile, kernel, initrd, firmware, boot hook and all prior `/etc` settings matched generation 85.
  - Four staged pack-plus-index medians were 923.5 → 483 and 493.5 → 298.5 ms. Three-range reads took 46.5 → 12 and 27.5 → 9.5 ms. The `.gzi` files were 56,536 and 51,400 bytes. The exact option file produced the same BGZF and index digests as screening; rebuilding the indexes, ordinary gzip and native restores, byte-range parity, CRC rejection, and unchanged inputs all passed.
- [ ] [serial] Switch from main through Clan and verify installed performance and the previous EFI payload. r[onix.britton-mac-pro.bgzf-streams]
