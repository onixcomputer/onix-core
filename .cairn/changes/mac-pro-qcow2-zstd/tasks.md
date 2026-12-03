## Mac Pro offline QCOW2 Zstandard

- [x] [serial] Screen native conversion and sparse restore on generation 68. r[onix.britton-mac-pro.qcow2-zstd]
  - Both parallel tree walkers returned exact paths but exceeded the CPU gate; neither ships. The official cache-signed `qemu-utils` 11.1.2 stage needed no trust or controller configuration change.
  - Zstandard at 64 KiB missed the mixed-data restore gate. At 128 KiB, zlib → Zstandard conversion was 12.315 → 1.989 s (system) and 12.021 → 0.532 s (mixed). Restore was 365.7 → 92.8 and 240.1 → 221.0 ms. Allocated size was within 2.2%, all images passed structural checks, and independent sparse restores matched every raw digest.
- [x] [serial] Qualify the exact Mac-only closure, native command and option file. r[onix.britton-mac-pro.qcow2-zstd]
  - The exact option-file bytes with the signed binary gave 10.092 → 1.950 and 13.213 → 0.506 s conversion, and 321.8 → 87.6 and 220.1 → 218.7 ms restore. Conversion CPU dropped from 10.134 to 2.084 and 13.417 to 0.761 s. Peak was at most 28.04 MiB across both formats and phases. File allocation, digests, geometry and sparse restoration reproduced the qualified screen.
  - The exact AArch64 toplevel has only the two new `/etc` entries. Existing profile, runtime units, boot inputs and management configuration match generation 68.
- [x] [serial] Activate through Clan and verify installed conversion and rollback assets. r[onix.britton-mac-pro.qcow2-zstd]
  - `onix-deploy --backend clan` activated the exact build from `a9ec641b072d` as generation 69 in slot 2. The boot ID, pinned management links, storage health and recovery files matched the baseline; generation 68 and its slot 1 payload remain intact. No units failed.
  - Four paired runs with the installed links gave 14.967 → 1.908 s and 12.060 → 0.509 s median conversion, and 334.5 → 94.5 ms and 266.5 → 156.2 ms restore. Conversion CPU fell from 15.035 → 2.045 s and 12.224 → 0.745 s. Peak RSS was at most 27.16 MiB; allocated archive bytes were within 2.11% of zlib. All structural, full digest and sparsity checks passed, and RAM scratch was removed.
