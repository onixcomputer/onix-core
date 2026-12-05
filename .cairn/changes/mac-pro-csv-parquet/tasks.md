## Mac Pro ordered CSV-to-Parquet conversion

- [x] [serial] Compare native CPU-bank budgets and qualify exact typed output. r[onix.britton-mac-pro.csv-parquet]
  - Six rotated trials at 1.60 million plain rows and 1.92 million rows across eight gzip shards. Default / default pinned / one pinned / eight pinned median elapsed was 231.2 / 130.6 / 477.3 / 159.8 ms and 260.4 / 163.5 / 745.4 / 187.9 ms. Eight pinned threads used 0.720 and 1.080 s CPU versus default's 1.255 and 1.585 s, and peak RSS fell from 408.0 → 321.7 and 451.6 → 367.6 MiB. The pinned 24-thread control was faster but consumed more memory and retained the unbounded session policy.
  - Exact cells, null/empty distinctions and row order matched, and output sizes were unchanged for the selected path. Neither smaller first-bank budget passed both timings. Keep the eight-thread budget within one bank.
- [x] [serial] Build and qualify the exact staged init file and malformed-input behavior. r[onix.britton-mac-pro.csv-parquet]
  - The `1v7h3151` closure adds only `/etc/mac-pro-duckdb-csv-parquet.sql`. Existing `/etc` entries, profile and DuckDB, kernel, initrd, firmware and boot hook matched generation 103. Targeted `nixfmt` passed.
  - Eight exact rotations gave default → preset medians of 225.9 → 175.2 ms and 264.2 → 177.0 ms. Peak tuned RSS was 320.2 and 370.1 MiB. The CLI read back all six settings. Every output cell and row position matched, and mistyped integers and unterminated quotes failed the strict COPY.
- [ ] [serial] Switch through Clan and verify the live COPY and prior EFI slot. r[onix.britton-mac-pro.csv-parquet]
