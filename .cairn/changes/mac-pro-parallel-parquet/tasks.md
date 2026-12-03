## Mac Pro parallel Parquet analytics

- [x] [serial] Screen direct, clustered and RAM-backed Parquet reports on generation 67. r[onix.britton-mac-pro.parallel-parquet]
  - The controller verified DuckDB 1.5.5 against its configured cache trust and copied that exact NAR over pinned SSH; the target store hash and contents matched. No target trust settings changed.
  - Direct twelve-worker scans missed paired latency on repeat, and disjoint CPU affinity did not recover it. Clustered Zstandard files improved the pair but missed the solo elapsed gate; clustered Snappy increased both fixture sizes by about 30%. None of these paths is the qualified optimization.
- [x] [serial] Build the exact Mac-only closure and qualify the RAM-backed report batch. r[onix.britton-mac-pro.parallel-parquet]
  - The `8m9z6b0w` closure adds only the verified DuckDB prefix and matching `/etc` preset. Targeted `nixfmt` passed; existing units, profile, kernel, initrd, firmware, kernel parameters and EFI hook match generation 67.
  - Four rotated trials included materializing the temporary sorted table and running forty ranges. Direct → cached elapsed was 613.73 → 357.43 ms (telemetry), 792.99 → 523.00 ms (artifacts), and 1085.89 → 501.81 ms (pair). Paired CPU time fell from 22.028 to 7.920 s; summed peak RSS rose from 271.89 to 2263.45 MiB. All ordered results, independently calculated counts and ID sums, and preset settings matched. This is a RAM-for-reuse tradeoff, not a one-off scan optimization.
- [ ] [serial] Switch through Clan and verify live scan performance and rollback assets. r[onix.britton-mac-pro.parallel-parquet]
