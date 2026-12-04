## Why

On a cold Apple NVMe, a narrow ordered Parquet report can read much more than its selected rows. Smaller Zstandard row groups let the installed DuckDB skip more of the file when the range predicate matches the sort key.

## What changes

The layout reduced physical reads, but the elapsed and same-file cache improvements did not consistently meet the live gates. Withdraw both Parquet trial presets and restore the exact generation 94 closure through Clan.
