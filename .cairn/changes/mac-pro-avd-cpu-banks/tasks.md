## Mac Pro AVD CPU banks

- [x] [serial] Screen unrestricted, shared performance-core and disjoint-bank placements with both decoder engines. r[onix.britton-mac-pro.avd-cpu-banks]
  - Three rotated pairs per arm gave elapsed medians of 3381.727, 3376.169 and 3292.540 ms, with summed CPU times of 16.782, 13.852 and 12.846 s. All three masks were verified on both slots. Encoded bytes and decoded-frame digests matched for both fixtures.
- [x] [serial] Stage the exact Mac-only generation and exercise the installed launcher contract. r[onix.britton-mac-pro.avd-cpu-banks]
  - The `gcnxr8zd` generation changes only the AVD launcher among profile commands. Kernel, initrd, firmware, EFI hook, FFmpeg, HDR filter, tmpfiles rules, Nix settings, slices, OpenBLAS launcher and management inputs matched generation 42. Targeted `nixfmt` and launcher build checks passed.
  - The staged launcher enforced both eight-core masks and kept full placement when unflagged. Four rotated pairs per arm measured 16.689 → 12.846 s of summed CPU time and 3427.952 → 3320.885 ms elapsed. Encoded bytes, all 120 decoded frames per output and BT.709 metadata matched. The combined cache invocation reproduced the same MP4, and invalid mode selections failed before launch.
- [ ] [serial] Switch through Clan from main and verify paired previews and the rollback payload. r[onix.britton-mac-pro.avd-cpu-banks]
