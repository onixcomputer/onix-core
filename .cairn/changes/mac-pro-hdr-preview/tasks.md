## Mac Pro 10-bit HDR preview

- [x] [serial] Qualify 10-bit hardware decode, direct GPU tone mapping, playback, and CPU cost on the physical Mac. r[onix.britton-mac-pro.avd-hdr-preview]
  - Each AVD engine emitted 120 P010 frames matching software decode. All 240 tone-mapped frames matched the same GPU filter with uploaded input. The PQ-tag negative control produced different pixels. Both H.264 MP4s decoded as limited-range BT.709; neither carried the intentionally supplied HDR mastering or content-light metadata.
  - Four 120-frame runs per arm, excluding encoding, measured 17.43 → 55.77 fps and 56.90 → 8.39 process CPU ms/frame (85.3% less). No matching decoder or GPU fault appeared.
- [x] [serial] Prebuild the exact preset closure and verify unchanged executable, driver, firmware, boot and management inputs. r[onix.britton-mac-pro.avd-hdr-preview]
  - The exact AArch64 closure included the tested preset bytes and retained generation 16's executable and firmware links, VA-API, Mesa, slice definitions, OpenSSH inputs, kernel and initrd. `nixfmt` and the pinned Cairn validation, proposal, design and tasks gates passed.
- [x] [serial] Activate through Clan from main. Verify the installed preset, the previous boot slot, and pinned management. r[onix.britton-mac-pro.avd-hdr-preview]
  - `onix-deploy --backend clan` activated generation 17 from `96cbed297483` in slot 2, with no reboot or new failed units. Pinned SSH, routes, device policy, recovery files and generation 16's slot 1 payload matched the baseline.
  - Both 120-frame installed-preset runs matched the software P010 and uploaded GPU references and decoded as limited-range BT.709 without HDR mastering or light metadata. Live decode and tone-map medians were 17.42 → 55.75 fps and 56.92 → 8.35 process CPU ms/frame. Scratch and jobs were removed; no matching driver faults appeared.
