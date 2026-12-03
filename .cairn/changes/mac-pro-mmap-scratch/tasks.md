## Mac Pro mmap scratch

- [x] [serial] Compare native 16 KiB base pages and 32 MiB shmem pages on large resident files. r[onix.britton-mac-pro.mmap-scratch]
  - Three rotated runs mapped all of both files with huge pages. Median first touch for 1 and 2 GiB was 15.562 → 0.763 ms and 31.098 → 0.829 ms. Minor faults fell from 16,386 to 34 and 32,770 to 66. Full-file BLAKE3 digests matched; materialization and scan medians improved. Warm page-stride time alone rose by 14% and 23%, so the scope is first-touch-heavy jobs, not warmed random access.
- [x] [serial] Build the exact Mac-only generation and qualify the fstab and mapped workload. r[onix.britton-mac-pro.mmap-scratch]
  - The `zijvcnbm` closure adds only the optional scratch entry to fstab. All other mount entries, profile commands, kernel, initrd, firmware, EFI hook, Nix settings, management and resource units matched generation 45. Targeted `nixfmt` passed.
  - The built fstab mounted with the intended bounds in an isolated namespace. Four rotated pairs per size had full huge-page coverage and identical file digests. Median first touch was 17.815 → 0.414 ms for 1 GiB and 29.474 → 1.184 ms for 2 GiB. Combined first-touch plus 24 passes fell from 26.001 to 8.563 ms and from 42.018 to 20.698 ms. Materialization and full-file scan gates passed.
- [ ] [serial] Switch through Clan from main and verify opt-in mounting, live throughput and EFI recovery. r[onix.britton-mac-pro.mmap-scratch]
