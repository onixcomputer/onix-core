## Mac Pro tiled AV1 previews

- [x] [serial] Screen CPU placement and AV1 stream options against the default decode path. r[onix.britton-mac-pro.av1-tiled-preview]
  - Three paired 96-frame 4K decodes gave 2.594 s stock, 2.947 s with eight threads on each performance bank, 3.109 s on equal die-local masks, and 3.196 s with an asymmetric split. All decoded digests matched. Separate banks saved 21.5% summed peak RSS but slowed the pair; do not change CPU placement.
  - On 1080p motion and texture fixtures, `fast-decode=1` and `=2` did not improve elapsed time on both inputs. Passing explicit tile parameters reduced median wall time from 634.948 to 473.273 ms and 881.858 to 585.381 ms for 180 decoded frames. CPU fell from 1.650 to 1.450 s and 2.270 to 1.880 s. Size changed by +0.08% and −1.58%; SSIM dropped by 0.000002 and 0.000120. Select 2×2 tiles.
- [x] [serial] Build and qualify the installed candidate preset, tile headers, fidelity and native decode timings. r[onix.britton-mac-pro.av1-tiled-preview]
  - The `hd28la5j` closure adds one parameter file and leaves the profile, existing SDR and HDR presets, decoder allocation, kernel, initrd, firmware, EFI hook, mounts, Nix, resource policies and management inputs unchanged. Targeted `nixfmt` and the system build passed.
  - Actual bitstream traces showed 1×1 baseline and 2×2 candidate grids. Four paired decode runs on the motion and texture fixtures took 675.892 → 472.471 ms and 920.787 → 547.787 ms. CPU fell 16.3% and 26.5%. Every run decoded all 180 frames; size, SSIM, cadence, geometry and all BT.709 tags passed.
- [ ] [serial] Activate through Clan from main and repeat the live decode and EFI verification. r[onix.britton-mac-pro.av1-tiled-preview]
