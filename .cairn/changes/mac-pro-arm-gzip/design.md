## Operator use

```bash
mac-pro-pigz-fast -n -p 4 -6 -c -- bundle.tar > bundle.tar.gz
```

The new command is pigz 2.8 linked to the zlib-ng compatibility build. The output is standard gzip; ordinary gzip can restore it. Use `-6` for the measured speed/size balance. `-1` made the tested streams about 21–32% larger than stock pigz at `-1`. Use stock pigz when compressed size or repeatable compressed bytes matter. `-n` omits filename and time headers; it does not make the new encoder's byte stream repeatable.

## Qualification

Compare four rotated pairs per arm on a tar of public Nix package bytes and a synthetic build log, at levels 6 and 1 with four workers on the first performance-core bank. Require at least 20% lower median elapsed and CPU time on both inputs at both levels. Bound each measured output to 4% growth at `-6` and 35% at `-1`. Verify full decoded digests with stock gzip, stdin-to-stdout streaming, reading the old stream and rejection of a bad CRC. Check the exact installed library, unchanged stock commands and retained EFI rollback after Clan activation.
