## Why

Large typed CSV exports spend time parsing records and building Parquet pages. On the Mac Pro, bounding DuckDB's pool to one performance bank can improve ordered conversion over the host-wide default without changing output rows or the native package.

## Scope

Expose one opt-in init file for DuckDB CSV-to-Parquet conversion. Keep the default session policy, existing Parquet and NDJSON presets, boot and management unchanged.
