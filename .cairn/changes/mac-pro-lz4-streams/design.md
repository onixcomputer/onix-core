## Operator use

```bash
(set -o noclobber; mac-pro-lz4 pack < scratch.tar > scratch.tar.lz4)
(set -o noclobber; mac-pro-lz4 restore < scratch.tar.lz4 > restored.tar)
```

`pack` uses two compression workers, LZ4 level 1, and independent 4 MiB blocks with the frame content checksum enabled. The ordinary LZ4 decoder can restore the result. `restore` uses the locked stock decoder and does not extract tar members or remove its input. On a pipeline, enable `pipefail`; failed commands can leave incomplete output. This is an opt-in speed path, not a replacement for denser Zstandard archives.

## Qualification

Compare the locked single-threaded CLI with two, four, and eight compression workers using the same level and frame settings. Use deterministic RAM-only tar files containing the running kernel, initrd, and OS binaries, and the running FFmpeg with its shared libraries. Rotate four matched runs each for the solo OS archive, solo media archive, and concurrent OS plus media batch. Accept the smallest worker count with medians at least 20% below stock for all three batches, at most 120 MiB per solo job and 240 MiB summed peak RSS for the paired batch, and at most 0.1% archive growth. Require stock restore to match each input byte-for-byte and confirm the frame checksum and independent-block flags.

Run the exact staged and installed commands in a bounded unprivileged unit. Repeat the same timing and output gates, confirm round trips with both decoder entry points and reject invalid usage, truncation, and a damaged checksum. Verify the Clan switch, retained generation and EFI payload, management, and storage checks.
