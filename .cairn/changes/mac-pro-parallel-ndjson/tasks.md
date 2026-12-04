## Mac Pro parallel NDJSON reports

- [x] [serial] Qualify typed scans and select a bounded worker budget. r[onix.britton-mac-pro.parallel-ndjson]
  - Three rotated jq / DuckDB one-worker / two-worker medians were 14.448 / 0.310 / 0.179 s for one large file and 10.721 / 0.233 / 0.142 s for eight shards. The corresponding two-worker CPU was 0.33 and 0.26 s; peak RSS was 106.42 and 90.19 MiB. Larger worker budgets missed the single-worker CPU bound on at least one fixture. Every report matched the independent counts and sums.
- [x] [serial] Build and qualify the exact Mac-only initializer and unchanged runtime inputs. r[onix.britton-mac-pro.parallel-ndjson]
  - Targeted `nixfmt` passed. The `83fh3n4m` closure adds only the initializer; jq, DuckDB, Parquet settings, kernel, initrd, firmware, boot hook and other `/etc` entries match generation 93.
  - Four staged rotations gave jq / single-worker / preset elapsed medians of 14.4595 / 0.311 / 0.1745 s and 10.715 / 0.233 / 0.1565 s. Every result matched and inputs were unchanged. Both threads, 512 MiB managed memory, disabled spill and disabled automatic extensions read back as configured; truncated input returned a parse error and no report.
- [x] [serial] Switch from main through Clan and verify installed reports and the previous EFI slot. r[onix.britton-mac-pro.parallel-ndjson]
  - `onix-deploy --backend clan` activated `48646aeb1530` as generation 94 in EFI slot 1 without a reboot or new failed units. Generation 93's profile and EFI slot 2 payload, rescue assets, storage, pinned management and prior presets matched.
  - Four installed rotations gave jq / single-worker / preset medians of 14.501 / 0.3155 / 0.2025 s for the 272.42 MB file and 10.7335 / 0.2335 / 0.153 s for the 202.43 MB shard set. Preset CPU was 0.375 and 0.26 s, with 105.56 and 90.03 MiB peak RSS. Every report and runtime setting matched staging, truncated input yielded no report, and inputs and transient cleanup checks passed.
