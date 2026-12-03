## Operator use

For repeated range reports over a fixed local Parquet snapshot, materialize a temporary table ordered by the frequently filtered key. Keep every report in the same DuckDB process so it reuses the table:

```sh
/etc/mac-pro-duckdb/bin/duckdb -batch -bail \
  -init /etc/mac-pro-duckdb-parquet.sql :memory: <<'SQL'
CREATE TEMP TABLE report_source AS
  SELECT id, service, latency_us, status FROM read_parquet('telemetry.parquet')
  ORDER BY service, id;
SELECT service, count(*), sum(latency_us) FROM report_source
  WHERE service BETWEEN 20 AND 28 AND status < 8 GROUP BY service ORDER BY service;
SELECT service, count(*), sum(latency_us) FROM report_source
  WHERE service BETWEEN 23 AND 31 AND status < 8 GROUP BY service ORDER BY service;
SQL
```

For artifact reports, use `build_class` as the first sort key. The source files are not rewritten and `:memory:` does not leave a database file. The initialization file allows twelve workers and 2 GiB of DuckDB-managed memory per process, not a hard process RSS cap. Allow room for memory overhead and spill files when sorting larger inputs. The bundled Parquet reader needs no extension download; the preset disables automatic extension installation and loading, not arbitrary SQL or filesystem access. Use trusted inputs. For a one-off scan, query Parquet directly; the cached path trades RAM and materialization time for reuse, and the plain twelve-worker direct-scan preset did not qualify.

## Qualification

Generate 20 million telemetry and 32 million artifact rows in local Zstandard Parquet. Run forty different ordered range-and-group reports per process, in one connection, both alone and together. Compare direct reads with the stock 24-worker setting against the exact preset and a temporary table ordered on the filter key. Time process startup, materialization, all reports and exit. Include four rotated trials per arm. Require at least 30% lower median elapsed time and 15% lower process CPU time for both jobs alone and the pair, with no more than 2.5 GiB summed peak RSS. Independently validate complete per-report row counts, ID sums and ordered result digests. Verify the worker, memory and extension settings at runtime and repeat through the installed paths after the Clan switch.
