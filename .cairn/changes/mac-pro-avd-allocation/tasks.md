## Mac Pro automatic AVD placement

- [x] [serial] Build the Mac-only closure with its pinned FFmpeg and compare boot, device, and management inputs. r[onix.britton-mac-pro.avd-allocation]
  - The `877zb9kc4mzd4z8mmybi8gkgzsxizjwc` closure adds one profile command. All existing `sw/bin` links, the kernel, initrd, firmware, EFI hook, SSH and network units, and the storage, CPU and AVD slices matched generation 26. `nixfmt` and the shell derivation checks passed.
- [x] [serial] Qualify the exact launcher on both physical engines, including saturation, failure, preview parity, and throughput. r[onix.britton-mac-pro.avd-allocation]
  - Both physical device nodes were open in their respective slices under non-root identities and private networking. The third caller returned 75; the non-root caller returned 77; a missing input returned the same failure as the control. A still-loaded slot with no lock was skipped and subsequent jobs reused both slots.
  - Four rotated pairs per arm processed two 120-frame 4K60 VP9 inputs through VA-API, Vulkan scaling, and CPU H.264 encoding. Median aggregate throughput was 61.96 → 109.18 fps (+76.2%). Both decoders produced the same frame hashes as the unrestricted jobs, with valid 1080p BT.709 output. No new failed units or matching driver faults appeared.
- [ ] [serial] Activate through Clan from main and verify the installed command, pinned management, and rollback payload. r[onix.britton-mac-pro.avd-allocation]
