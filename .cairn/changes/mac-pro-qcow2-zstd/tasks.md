## Mac Pro offline QCOW2 Zstandard

- [x] [serial] Screen native conversion and sparse restore on generation 68. r[onix.britton-mac-pro.qcow2-zstd]
  - Both parallel tree walkers returned exact paths but exceeded the CPU gate; neither ships. The official cache-signed `qemu-utils` 11.1.2 stage needed no trust or controller configuration change.
  - Zstandard at 64 KiB missed the mixed-data restore gate. At 128 KiB, zlib → Zstandard conversion was 12.315 → 1.989 s (system) and 12.021 → 0.532 s (mixed). Restore was 365.7 → 92.8 and 240.1 → 221.0 ms. Allocated size was within 2.2%, all images passed structural checks, and independent sparse restores matched every raw digest.
- [ ] [serial] Qualify the exact Mac-only closure, native command and option file. r[onix.britton-mac-pro.qcow2-zstd]
  - The exact option-file bytes with the signed binary gave 10.092 → 1.950 and 13.213 → 0.506 s conversion, and 321.8 → 87.6 and 220.1 → 218.7 ms restore. Conversion CPU dropped from 10.134 to 2.084 and 13.417 to 0.761 s. Peak was at most 28.04 MiB across both formats and phases. File allocation, digests, geometry and sparse restoration reproduced the qualified screen.
- [ ] [serial] Activate through Clan and verify installed conversion and rollback assets. r[onix.britton-mac-pro.qcow2-zstd]
