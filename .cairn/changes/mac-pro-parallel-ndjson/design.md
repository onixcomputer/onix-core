## Operator use

For trusted local newline-delimited JSON with numeric `seq`, `bucket`, `severity` and `bytes` fields:

```sh
taskset -c 4-11 /etc/mac-pro-duckdb/bin/duckdb -batch -bail -csv -noheader \
  -init /etc/mac-pro-duckdb-ndjson.sql :memory: <<'SQL'
SELECT bucket, count(*), sum(seq), sum(bytes)
FROM read_ndjson('events/*.ndjson',
  columns = {seq: 'BIGINT', bucket: 'INTEGER', severity: 'INTEGER', bytes: 'BIGINT'},
  ignore_errors = false, maximum_object_size = 1048576)
WHERE severity >= 3
GROUP BY bucket ORDER BY bucket;
SQL
```

Set an explicit schema and ordering for reproducible reports. Only publish output after a successful exit. The bundled JSON reader needs no extension download. The preset allows two DuckDB workers and 512 MiB of DuckDB-managed memory, not a hard process RSS limit. It disables temporary spill; queries that need more heap can fail rather than write to disk. It is neither a general jq replacement nor a sandbox. The source files are read-only inputs for this query.

## Qualification

In private RAM on Avalanche CPUs 4–11, compare jq's streaming ordered reduction with the same typed DuckDB scan at one, two, four, eight and twelve workers. Use a 1.4-million-row NDJSON file and eight shards totaling 1.04 million rows, with nested unused fields and escaped and Unicode strings. Independently compute every ordered group, count and both sums, and verify all output bytes and unchanged sources.

Require 75% less median elapsed and CPU than jq, worst elapsed at most 40% of jq's median, and at least 25% lower median elapsed than a single DuckDB worker. Require process CPU within 1.4× the single-worker median and at least 1.2× elapsed to show parallel work, with peak RSS at most 640 MiB. Repeat with the exact built and installed preset, read back the runtime settings and reject truncated input without publishing a report.
