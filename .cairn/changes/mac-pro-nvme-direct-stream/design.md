## Operator use

```bash
set -o pipefail
mac-pro-nvme-read bundle.tar | sha256sum
```

Use for large local files on the internal root filesystem that are not expected to be read again soon. The command reads exactly one regular file and streams it to stdout with 64 MiB direct reads. It does not request eviction of existing cached pages and does not retry errors with an ordinary buffered read. Use `cat` or an application's normal reader for hot or frequently reused files. Direct I/O can trade lower cache use for lower throughput; a broken pipe or read error can leave a partial output, so check the pipeline status.

## Qualification

Compare four rotated full-file reads from the same cold 2 GiB-plus-tail ext4 fixture. Check residency with `fincore` and require the physical Apple NVMe read counter to advance by at least the fixture size minus 1 MiB. The installed command must retain at least 85% of median cold buffered throughput, with no direct run over 1.5× the buffered median, and leave at most 1 MiB of the input resident per cold sample. An already warm input must retain at least 95% of its cached bytes. Compare full stream digests including the unaligned tail, and check ordinary files with spaces and rejection of non-files and files on other filesystems. Verify unchanged queue, management, boot, and rollback state after Clan deployment.
