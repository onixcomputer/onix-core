## Why

On a cold Apple NVMe, a narrow ordered Parquet report can read much more than its selected rows. Smaller Zstandard row groups let the installed DuckDB skip more of the file when the range predicate matches the sort key.

## What changes

Add an opt-in writer for 16,384-row groups ordered by `event_id` and a reader preset that caches Parquet metadata during a batch on immutable files. Leave source archives, current readers, the NVMe queue and all host defaults unchanged.
