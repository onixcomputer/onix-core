## Why

A streaming jq reduction spends a full CPU on parsing and accumulating large NDJSON reports. The Mac Pro's installed DuckDB can project typed columns and aggregate them in parallel. Two workers improve the scan over one without the CPU or RSS cost of the larger budgets.

## What changes

Expose a two-worker DuckDB initialization file for opt-in local NDJSON reports, with bounded managed memory, no disk spill and no automatic extension downloads. Leave jq, Parquet reports and all host defaults unchanged.
