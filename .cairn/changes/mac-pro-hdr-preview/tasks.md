## Mac Pro 10-bit HDR preview

- [x] [serial] Qualify 10-bit hardware decode, direct GPU tone mapping, playback, and CPU cost on the physical Mac. r[onix.britton-mac-pro.avd-hdr-preview]
  - Each AVD engine emitted 120 P010 frames matching software decode. All 240 tone-mapped frames matched the same GPU filter with uploaded input. The PQ-tag negative control produced different pixels. Both H.264 MP4s decoded as limited-range BT.709; neither carried the intentionally supplied HDR mastering or content-light metadata.
  - Four 120-frame runs per arm, excluding encoding, measured 17.43 → 55.77 fps and 56.90 → 8.39 process CPU ms/frame (85.3% less). No matching decoder or GPU fault appeared.
- [ ] [serial] Prebuild the exact preset closure and verify unchanged executable, driver, firmware, boot and management inputs. r[onix.britton-mac-pro.avd-hdr-preview]
- [ ] [serial] Activate through Clan from main. Verify the installed preset, the previous boot slot, and pinned management. r[onix.britton-mac-pro.avd-hdr-preview]
