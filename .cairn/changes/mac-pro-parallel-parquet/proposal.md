## Why

Repeated range reports needlessly decode the same Parquet data. A temporary sorted DuckDB table lets the M2 Ultra share that work across queries and use its RAM for the materialized data. The direct twelve-worker budget alone did not consistently preserve paired latency and is not the optimization.

## What changes

Expose the locked native DuckDB binary and an explicit initialization file for repeated local reports on `britton-mac-pro`. Use ordered temporary tables within the same process. The preset caps workers and managed memory and disables automatic extension loading and installation. It does not change the global profile, trust policy, services, system-wide resource settings, source files or boot inputs.
