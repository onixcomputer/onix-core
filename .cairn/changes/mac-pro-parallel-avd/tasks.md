## Mac Pro dual decoder placement

- [x] [serial] Qualify decoder assignment, frame parity, throughput, and CPU cost on the two physical Request API engines. r[onix.britton-mac-pro.avd-parallel]
  - Default concurrent jobs both streamed on `/dev/video0`. Device-isolated jobs streamed on `/dev/video0` and `/dev/video1`, respectively, and both matched software hashes for all 180 4K VP9 Profile 0 frames. Untraced ABBA medians were 60.81 → 121.03 aggregate fps and 0.959 → 0.915 process CPU ms/frame. Each split stream cleared 60 fps. No AVD or IOMMU fault was observed.
- [x] [serial] Prebuild the Mac-only slice declarations and verify that management, boot, and media-driver inputs are unchanged. r[onix.britton-mac-pro.avd-parallel]
  - The AArch64 profile contains both closed slice allowlists, each with the existing renderer and exactly its own stable video/media pair. Kernel, initrd, profile binaries, graphics rule, OpenSSH configuration, and authorized keys match generation 13.
- [ ] [serial] Switch via Clan, qualify installed slice assignment and verify both boot slots. r[onix.britton-mac-pro.avd-parallel]
