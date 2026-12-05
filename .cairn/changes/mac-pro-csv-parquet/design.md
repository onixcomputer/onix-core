## Operator use

For trusted local UTF-8 CSV, provide the actual typed schema, exact dialect, and an explicit ordered list of input files. Gzip shards can be supplied directly. Use a fresh output in a directory you control, and publish it only after a zero exit. A failing COPY can leave a partial destination.

```bash
taskset -c 4-11 /etc/mac-pro-duckdb/bin/duckdb -batch -bail \
  -init /etc/mac-pro-duckdb-csv-parquet.sql :memory: <<'SQL'
COPY (
  SELECT * FROM read_csv(['part-00.csv.gz', 'part-01.csv.gz'],
    columns={seq:'BIGINT', sensor:'INTEGER', severity:'INTEGER',
             bytes:'BIGINT', elapsed_ns:'BIGINT', asset:'VARCHAR'},
    auto_detect=false, header=true, delim=',', quote='"', escape='"',
    nullstr='\N', allow_quoted_nulls=false,
    strict_mode=true, ignore_errors=false, parallel=true, max_line_size=65536)
) TO 'output.parquet' (FORMAT PARQUET, COMPRESSION ZSTD,
  COMPRESSION_LEVEL 3, ROW_GROUP_SIZE 65536);
SQL
```

The preset uses eight DuckDB threads, an 896 MiB DuckDB-managed memory budget (not an RSS limit), and retains insertion order. It disables disk spill and automatic extension loads; jobs too large for that budget can fail. It is not a sandbox, a schema validator for arbitrary CSV headers, or a general DuckDB default. Order is taken from the explicit input sequence for this COPY.

## Qualification

Rotate the default and bank-pinned default, one/two/four/eight/twelve workers on CPUs 4–11, and eight/twelve/sixteen over both banks. Convert 1.60 million rows of plain CSV and 1.92 million rows in eight gzip shards. Verify every typed cell and row position independently, including quoted separators, escaped quotes, CRLF in quoted fields, UTF-8, null and empty strings. Require output within 3% of default size, no changes to inputs, peak RSS at most 640 MiB, worst elapsed within 20% of default, and median elapsed at least 20% below one worker. Relative to the unpinned default, require either 15% better elapsed and no more than 10% extra CPU, or 35% lower peak RSS with at most 11% extra elapsed and 10% extra CPU. Prefer a single-bank fit over using both banks.

Repeat with the exact built and installed settings and verify strict errors for malformed or mistyped CSV. The timings are for RAM-backed conversion, not cold-disk ingestion. Preserve the previous EFI slot during the Clan switch.
