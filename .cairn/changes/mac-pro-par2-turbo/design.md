## Operator use

Run from the archive directory with a new parity set name:

```sh
par2 create -t2 -m128 -s262144 -r8 -n2 archive.par2 part-a.tar part-b.tar
par2 verify -t2 -m128 archive.par2
```

Retain the index and both recovery volumes separately from the original files. `par2 repair -t2 -m128 archive.par2` may modify damaged files; run it on a copy of the archive and its recovery set before replacing originals. PAR2 is not a backup; recovery is limited by the available parity blocks. The thread and memory flags are per command, not machine-wide limits.

## Qualification

Use deterministic RAM fixtures totaling 100,663,335 bytes in one file and 107,053,949 bytes across three files, including nonaligned tails. Create two standard recovery volumes plus the index with a 256 KiB block size, 8% redundancy, and `-m128`. Rotate four trials per arm. Compare stock 1.4.0 with four workers to Turbo 1.5.0 with two; require at least 30% less elapsed time and 20% less process CPU time on both shapes, with peak RSS at most 240 MiB and total PAR2 size within 2% of stock.

Verify intact and corrupted states in both directions. For each fixture, damage one block and, in the multipart case, remove the small index input. Stock must repair the Turbo set, and Turbo must repair the stock set, with matching SHA-256 for every restored input. Repeat with the exact pinned binaries and the installed profile. Verify the previous EFI payload, pinned management, storage and unchanged host settings after switching through Clan.
