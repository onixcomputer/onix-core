## Mac Pro opt-in preview

- [x] [serial] Build the single-feature FFmpeg variant natively and qualify generated 4K previews, frame parity, and filter CPU and throughput. r[onix.britton-mac-pro.avd-preview]
  - Both physical AVD paths produced 120 scaled frames matching the same GPU filter with uploaded input. Stock FFmpeg decoded both complete 1920×1080 BT.709 H.264 MP4s without errors. Each proof selected the Apple M2 Ultra GPU and its intended decoder.
  - With four filter-only runs per arm (120 frames per run), CPU scaling and direct GPU scaling measured 54.69 → 56.69 fps and 13.01 → 4.34 process CPU ms/frame (66.6% less). No matching GPU or decoder faults appeared.
- [x] [serial] Prebuild the Mac-only closure and compare stock FFmpeg, graphics, decoder slices, kernel, initrd, and management policy. r[onix.britton-mac-pro.avd-preview]
  - The exact AArch64 closure resolved `ffmpeg-asahi` to the qualified build. Stock FFmpeg, `ffprobe`, `vainfo`, VA-API, Mesa, both slices, OpenSSH policy, kernel and initrd matched generation 15. `nixfmt` and Cairn validation, proposal, design and tasks gates passed.
- [ ] [serial] Activate through Clan from main. Verify the installed command on both decoder slices, pinned management, and the previous slot. r[onix.britton-mac-pro.avd-preview]
