## Mac Pro TIFF tile crops

- [x] [serial] Measure small region reads from the physical Apple NVMe and qualify exact samples. r[onix.britton-mac-pro.tiff-tile-crop]
  - One, two and four workers passed; select one. Three rotated cold medians were 179 → 40 ms (RGB) and 375 → 45 ms (grayscale); warm medians were 156 → 36 and 379 → 43 ms. Cold drive reads fell from 314,597,376 → 14,442,496 and 105,185,280 → 5,144,576 bytes. Source cache residency fell by more than 95%; both crops matched every original sample.
- [x] [serial] Build the exact Mac-only generation and qualify the installed executable, option bytes and unchanged runtime inputs. r[onix.britton-mac-pro.tiff-tile-crop]
  - Targeted `nixfmt` passed. The `9afrh6mr` closure adds only the two TIFF crop `/etc` links; kernel, initrd, firmware, install-boot hook, profile commands and existing `/etc` entries match generation 88.
  - Six staged rotations using the exact binary and option bytes passed in each cache state. Cold medians were 178 → 40.5 ms (RGB) and 375 → 45.5 ms (grayscale), with the same read counts as screening. Every crop matched the original samples and expected tags; both out-of-bounds crops failed and the archives were unchanged.
  - Generation 89 exposed libvips' basename dispatch: the original `/etc/mac-pro-vips` link did not launch the driver. The `r9kgbcgi` correction changes only the executable path, preserving `vips` as the basename. Six staged rotations now invoke that exact basename and option file; cold medians were 178.5 → 41.5 ms (RGB) and 375 → 44.5 ms (grayscale), and pixel, tag and rejection checks passed.
- [ ] [serial] Switch from main through Clan and verify installed crops and the previous EFI payload. r[onix.britton-mac-pro.tiff-tile-crop]
