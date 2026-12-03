## Mac Pro SIMD parity archives

- [x] [serial] Screen the hardware-backed parity path and select a bounded worker count. r[onix.britton-mac-pro.par2-turbo]
  - The candidate threaded LZ4 decoder was inconsistent on independent frames and did not preserve mixed-frame compatibility, so the existing restore path was left intact.
  - Cache-signed native PAR2 tools 1.4.0 (stock) and 1.5.0 (Turbo) passed exact cross-repair. Four rotations gave stock-four → Turbo-two medians of 1,619.4 → 224.4 ms (single) and 2,039.6 → 234.8 ms (multipart). The two-worker mode was within 5% of four-worker Turbo wall time and used less process CPU on both. Each set kept two recovery volumes and the index; Turbo added 12 bytes per set.
- [x] [serial] Build the exact Mac-only profile and qualify its signed command and recovery. r[onix.britton-mac-pro.par2-turbo]
  - The `kwzpf9d3` candidate adds only the four `par2` commands among profile binaries, resolving to the same cache-signed AArch64 binary. Targeted `nixfmt` passed; kernel, initrd, firmware, EFI hook, mounts, checked units, graphics and Nix inputs matched generation 63. The intervening Kiln pin had already been evaluated to the generation 63 toplevel.
  - The exact pinned package repeated four rotations at 1,799.1 → 220.5 and 1,835.2 → 235.7 ms. Both directions detected fixture damage, repaired the damaged block and missing small file, and restored the original digests and volume counts inside the resource gates.
- [ ] [serial] Activate through Clan and verify installed creation, cross-repair and retained EFI recovery. r[onix.britton-mac-pro.par2-turbo]
