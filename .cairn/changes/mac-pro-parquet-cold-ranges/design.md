## Disposition

Rejected for rollout. Restore the pretrial DuckDB and NVMe configuration without either trial preset.

## Trial design

The writer sorted by a unique integer event key and used 16,384-row Zstandard groups. A separate two-worker reader tried connection-local footer reuse so a batch of narrow reports on an immutable file could avoid reloading metadata. The fused OR query retained result parity but defeated row-group pruning.

## Qualification

Generate ordered sensor and artifact fixtures with 4,195,637 and 3,674,119 rows on the Apple NVMe's ext4 root device. Hold codec, compression level and sort key constant; compare the default 122,880-row groups with 16,384, 32,768 and 65,536. Confirm zero input residency using per-file eviction for every three-range batch. Measure elapsed time, device read sectors and file residency; validate every ordered report against independent counts and sums. Check partial groups, unchanged hashes and an all-column warm scan with row count and digest parity. Time the writer including sort and exit.

Require at least 35% less median cold device traffic and residency, worst candidate device reads at most 80% of the least baseline, at least 15% lower median range elapsed and worst elapsed within 10% of the baseline median. Limit range and full-scan peak RSS to 320 and 640 MiB; allow at most 15% increase in full-scan elapsed, 20% in full-scan CPU and write elapsed, and 5% in archive bytes. Qualify the installed writer and reader files together. On the same small-group file, compare the two-worker reader with and without caching; require at least 10% lower median sensor elapsed and no more than 12% higher artifact elapsed, at identical results.
