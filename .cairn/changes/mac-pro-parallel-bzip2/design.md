## Operator use

```bash
(set -o noclobber; lbzip2 -dc -n 2 -- archive.tar.bz2 > archive.tar)
```

`-c` keeps the source. Check the exit status before using the output: a corrupt archive can leave partial decoded bytes. Pass `-n 2` to bound the decode workers; this does not change stock `bzip2` or the default worker count of `lbzip2`.

## Qualification

Use a deterministic tar of the locked systemd and FFmpeg outputs. Encode one ordinary bzip2 stream and a concatenation of independently encoded 16 MiB members with the stock writer. In four rotated runs per archive and decoder, time full restores to tmpfs. Require SHA-256 parity in every run, at least 30% lower median wall time per archive, no more than 1.5 times the median process CPU time, and peak measured RSS at most 256 MiB. Select the smallest passing worker count. Test stdin, preservation of the compressed input, a path with spaces and a leading dash, CRC corruption in either stream layout, and truncation. Repeat with the exact native binary selected by the candidate profile and again after activation.
