## Mac Pro cold Parquet ranges

- [x] [serial] Qualify ordered Parquet row groups against physical internal NVMe reads. r[onix.britton-mac-pro.parquet-cold-ranges]
  - All three smaller sizes qualified. Select 16,384 rows for the lowest combined median physical read bytes. Three rotated cold batches gave 40 → 27 ms and 51 → 25 ms, reading 14,954,496 → 4,812,800 and 18,104,320 → 4,403,200 bytes respectively. File growth was 1.27% (sensor) and 2.19% (artifact); warm full scans and write cost stayed within bounds.
- [x] [serial] Build the exact Mac-only writer and verify unchanged runtime inputs and row parity. r[onix.britton-mac-pro.parquet-cold-ranges]
  - Targeted `nixfmt` passed. The `lnvv0i1g` closure adds only the writer; DuckDB, earlier presets, kernel, initrd, firmware, boot hook and other `/etc` entries match generation 94.
  - The exact writer sorted descending input and reproduced both screened archive hashes, row group boundaries and partial groups. Six staged rotations gave cold medians of 35.5 → 26.5 and 45 → 22.5 ms. Device reads were 11,808,768 → 4,812,800 and 16,007,168 → 4,403,200 bytes; every range, full-row scan and resource bound passed.
  - Generation 95 read 4,812,800 (sensor) and 4,927,488 (artifact) bytes with the writer, but the sensor's 29.5 → 27 ms gain missed the 15% elapsed gate. The 32,768-row repeat missed the sensor worst-elapsed bound (42 ms against a 40.15 ms limit), so do not change the writer's group size.
  - With the staged reader initializer, six same-file rotations gave stock / 16,384 uncached / 16,384 cached medians of 43 / 31.5 / 25.5 ms (sensor) and 42 / 22 / 20 ms (artifact). The original timing, physical read, write and full-scan gates and both matched-file checks passed. Settings, archive bytes and output digests matched.
  - Targeted `nixfmt` passed for `x8q9fznf`. It adds only the reader initializer, with the same bytes used in the paired proof. The writer and all earlier runtime and boot inputs match generation 95.
- [ ] [serial] Switch through Clan and verify installed cold range performance and previous EFI slot. r[onix.britton-mac-pro.parquet-cold-ranges]
