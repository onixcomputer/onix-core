## Operator use

```bash
mac-pro-zstd pack < archive.tar > archive.tar.zst
mac-pro-zstd --bank 1 restore < archive.tar.zst > archive.tar
```

`pack` uses eight level-3 workers and `restore` four decoder workers, both pinned to CPUs 4–11 unless `--bank 1` selects 16–23. Omitting the flag keeps the previous command shape. Ordinary Zstandard streams still restore, single ordinary frames still cannot gain parallel decoding, and the archive format is unchanged. Two pack jobs do not benefit from splitting banks because each already fills eight workers; use `--bank` when a stream job must avoid contending with another banked job instead.

## Qualification

Use 512 MiB of deterministic incompressible data. Compare the previous unpinned preset with the new default and `--bank 1` on pack and restore, six rotated repetitions each. Require at least 15% lower median elapsed and 25% lower median CPU on both operations for the default bank, byte-identical archives and restores across all arms and banks, a worst run at least 10% below the previous worst, and no more than 1% size change. Check that an invalid bank and missing arguments exit 64. Repeat with the exact staged and installed preset and preserve the previous EFI slot through the gated Clan switch.
