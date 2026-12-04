## Operator use

For trusted local data with a non-null, unique integer `event_id` and repeated small ranges on that key, write a new Parquet file. With the source `events.parquet` in the current directory:

```bash
(
  set -euo pipefail
  work=$(mktemp -d "$PWD/parquet-range.XXXXXXXX")
  cd -- "$work"
  taskset -c 4-11 /etc/mac-pro-duckdb/bin/duckdb -batch -bail -no-init :memory: <<'SQL'
SET threads = 1;
SET memory_limit = '1536MiB';
SET temp_directory = '';
SET autoinstall_known_extensions = false;
SET autoload_known_extensions = false;
CREATE TEMP VIEW range_source AS SELECT * FROM read_parquet('../events.parquet');
SET VARIABLE range_destination = 'events.parquet';
.read /etc/mac-pro-duckdb-parquet-range.sql
SQL
  printf '%s\n' "$work/events.parquet"
)
```

Use the new file only after success and keep the original. The writer sorts by `event_id` and uses stock-readable level-3 Zstandard. The fresh directory prevents overwriting the source, and the sort can fail if it exceeds the managed-memory budget. That budget is not an RSS limit. Query the new file with a direct predicate such as `event_id >= 25199 AND event_id < 30729`. This layout targets latency and physical reads for narrow cold ranges, not all filters or full-scan throughput. It does not promise to retain application-specific Parquet metadata.

## Qualification

Generate ordered sensor and artifact fixtures with 4,195,637 and 3,674,119 rows on the Apple NVMe's ext4 root device. Hold codec, compression level and sort key constant; compare the default 122,880-row groups with 16,384, 32,768 and 65,536. Confirm zero input residency using per-file eviction for every three-range batch. Measure elapsed time, device read sectors and file residency; validate every ordered report against independent counts and sums. Check partial groups, unchanged hashes and an all-column warm scan with row count and digest parity. Time the writer including sort and exit.

Require at least 35% less median cold device traffic and residency, worst candidate device reads at most 80% of the least baseline, at least 15% lower median range elapsed and worst elapsed within 10% of the baseline median. Limit range and full-scan peak RSS to 320 and 640 MiB; allow at most 15% increase in full-scan elapsed, 20% in full-scan CPU and write elapsed, and 5% in archive bytes. Qualify the exact installed writer file as well as the screened option.
