## Operator use

```bash
(set -o noclobber; mac-pro-gunzip-parallel archive.tar.gz > archive.tar)
```

Pass one regular file. The command writes decoded bytes to stdout without deleting the archive, and verifies gzip CRCs. Check the exit status before using the output: a failed restore can leave partial output. Use stock `gzip -dc` for piped input or where a single worker is preferable. Four decoding workers plus reader and coordinator threads trade more total CPU time for lower elapsed time. Peak working memory depends on the input.

## Qualification

Build a reproducible tar of pinned LLVM, Mesa, FFmpeg, and Asahi kernel files. Encode it with GNU gzip and pigz. Rotate four timed runs per writer and decoder, restoring to tmpfs, and compare every complete output against the source SHA-256. Compared with `libdeflate-gunzip`, require at least 20% lower median wall time per writer, at most 3.5 times its median aggregate CPU time, at most 512 MiB peak RSS on this fixture, and no candidate run exceeding 1.5 times the control median. Select the smallest passing worker count. Test concatenated members, paths starting with a dash, missing and nonregular inputs, invalid CRCs, and truncation. Repeat with the exact launcher before and after the Clan switch.
