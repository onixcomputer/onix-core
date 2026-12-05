## Operator use

```bash
/etc/mac-pro-manifest-sort ./files.nul > ./sorted.nul
```

The launcher sorts complete NUL-delimited records by byte, preserves duplicate records, and reads stdin if there are no file arguments. It takes filenames, not sort flags. Spell a local file named `-` as `./-`. Use a separate output and consume it only after a successful exit. Existing `sort` remains available for keys, uniqueness or other locales.

It runs two GNU sort workers on Mac Pro CPUs 4–11 with a 128 MiB initial sort buffer, not a hard memory limit. Intermediate runs use GNU sort's normal temporary directory (set `TMPDIR` for fast scratch). Large inputs can spill; a caller who wants the measured RAM-backed behavior needs enough RAM-backed scratch for the input, output and runs. Disk-spill performance was not measured.

## Qualification

In private RAM, compare `LC_ALL=C sort -z`, the same on CPUs 4–11, and bounded two/four/eight-worker variants with 128–384 MiB buffers. Use 1,048,576 long build paths plus edge records and 4,194,304 shorter media paths plus edge records. Include duplicate and empty records, whitespace and non-UTF-8 bytes. Require exact sorted output, peak process RSS at most 384 MiB, and worst elapsed within 20% of stock. Each layout must either improve median elapsed by 15% without more than 5% extra CPU or RSS growth, or cut peak RSS by 35% while allowing at most 11% more elapsed and 12% more CPU. Choose the smallest passing worker count.

Repeat with the exact staged and installed launcher, check stdin, multiple input files and unusual pathnames, and preserve the previous EFI slot during the gated Clan deployment.
