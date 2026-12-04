## Mac Pro parallel NDJSON reports

- [x] [serial] Qualify typed scans and select a bounded worker budget. r[onix.britton-mac-pro.parallel-ndjson]
  - Three rotated jq / DuckDB one-worker / two-worker medians were 14.448 / 0.310 / 0.179 s for one large file and 10.721 / 0.233 / 0.142 s for eight shards. The corresponding two-worker CPU was 0.33 and 0.26 s; peak RSS was 106.42 and 90.19 MiB. Larger worker budgets missed the single-worker CPU bound on at least one fixture. Every report matched the independent counts and sums.
- [x] [serial] Build and qualify the exact Mac-only initializer and unchanged runtime inputs. r[onix.britton-mac-pro.parallel-ndjson]
  - Targeted `nixfmt` passed. The `83fh3n4m` closure adds only the initializer; jq, DuckDB, Parquet settings, kernel, initrd, firmware, boot hook and other `/etc` entries match generation 93.
  - Four staged rotations gave jq / single-worker / preset elapsed medians of 14.4595 / 0.311 / 0.1745 s and 10.715 / 0.233 / 0.1565 s. Every result matched and inputs were unchanged. Both threads, 512 MiB managed memory, disabled spill and disabled automatic extensions read back as configured; truncated input returned a parse error and no report.
- [ ] [serial] Switch from main through Clan and verify installed reports and the previous EFI slot. r[onix.britton-mac-pro.parallel-ndjson]
