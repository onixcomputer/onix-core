## Operator use

```bash
mac-pro-nvme-write ./bundle.tar < /run/mac-pro-ram-builds/project/bundle.tar
```

Use for large, stable artifacts already in RAM and destined for a new file on the Mac Pro's internal ext4 root filesystem. Stdin must be a regular file opened at byte zero; pipes are not accepted. The command copies bytes, not source metadata. It writes to a private file in the destination directory, uses direct I/O for the aligned portion, and synchronizes any buffered tail before publication. A hard link publishes the complete file without replacing an existing name. The parent directory is synchronized before reporting success. Use a trusted destination directory. Use normal buffered copies for files you intend to read again immediately; this command does not control caching of the input file.

## Qualification

Compare four rotated pairs of synchronized copies from a RAM-staged 1 GiB file with an unaligned tail. Include file and directory synchronization in both timings. Verify full digests and size, actual Apple NVMe write counters, and destination cache residency before verification reads. Require at least 15% lower median wall and CPU time, no target run above 1.5 times the buffered median, and at most one 16 KiB page resident after each target copy. Check small, empty and unprivileged copies, non-regular input, and no replacement of existing files or symlinks. Verify the same gates and unchanged host controls after Clan activation.
