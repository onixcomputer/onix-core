## Operator use

For a trusted, single-member gzip file with a known, modest decoded size:

```bash
(set -o noclobber; libdeflate-gunzip -dc -- archive.tar.gz > archive.tar)
```

`-c` preserves the input; check the command status before using the output. Libdeflate is a [whole-buffer decoder](https://github.com/ebiggers/libdeflate/tree/v1.26#api), not a streaming replacement for GNU gzip. Budget RAM for the compressed file and decoded data; use stock gzip for piped input, unknown or large decoded sizes, or concatenated members.

## Qualification

Create a deterministic tar of the deployed Apple kernel image, systemd, and FFmpeg outputs and encode it independently with GNU gzip and four-worker pigz at level 6. In the existing performance slice, pin both readers to CPU 8. Time a complete restore to tmpfs; require a matching SHA-256 on every run and rejection of a corrupted gzip CRC. On each writer, require at least 35% lower median elapsed time and 30% fewer median user cycles, counted on the Avalanche PMU. Repeat with the installed command after the gated Clan switch. The only profile addition is the decoder link.
