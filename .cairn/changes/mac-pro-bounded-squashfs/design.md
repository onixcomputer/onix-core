## Operator use

Use a new destination. This example produces a reproducible package-tree image with root ownership and no xattrs; do not use those metadata options to back up a tree whose ownership or xattrs must be preserved.

```bash
outdir=$(mktemp -d)
mksquashfs ./package-tree "$outdir/tree.squashfs" -noappend -keep-as-directory \
  -comp zstd -Xcompression-level 3 -b 128K -processors 2 -mem 256M \
  -all-root -no-xattrs -mkfs-time 0 -all-time 0
```

`-processors 2` limits the image builder's workers. `-mem 256M` is its buffer budget, not a process memory limit. No mount is needed to inspect or extract an image with `unsquashfs`.

## Qualification

Build fixed-timestamp Zstandard images of pinned Mesa and of a combined systemd and FFmpeg tree. Use the same metadata and block options for one, two and four workers, in four rotated runs each. Require at least 30% lower median wall time for each fixture, no more than 1.35 times the one-worker median CPU time, at most 384 MiB peak builder RSS, and an identical SHA-256 for each complete output. Check compression and block size, extract the reference images without privileges, and compare the full file and symlink trees. Select the smallest passing budget. Repeat with the exact selected tools and the activated generation.
