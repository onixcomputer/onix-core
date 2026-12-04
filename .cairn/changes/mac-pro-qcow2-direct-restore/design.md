## Operator use

Use a trusted, quiescent, standalone QCOW2 file and create a fresh output directory on the Mac Pro's internal ext4 filesystem. Do not use a raw device, an existing destination, or an image in use by a guest. In Bash:

```bash
source="$PWD/snapshot.qcow2"
if [ -f "$source" ] && mapfile -t opts < /etc/mac-pro-qcow2-direct-restore.opts &&
   out=$(mktemp -d --tmpdir=/var/tmp mac-pro-restore.XXXXXX); then
  /etc/mac-pro-qemu-img convert "${opts[@]}" "$source" "$out/snapshot.raw" &&
    sync -d -- "$out/snapshot.raw" && printf '%s\n' "$out/snapshot.raw"
fi
```

Use the new file only after both commands succeed. A failed conversion can leave a partial file in the new directory. The cache option applies only to output; it does not evict the source or change host defaults. Direct output is useful when staging an image for later use. Prefer the usual buffered recipe if you will read it immediately.

## Qualification

Generate two 1 GiB-plus-4 KiB sparse images: repeated slices of the installed FFmpeg library and mixed deterministic records and random bytes. Pack both as validated, standalone 128 KiB Zstandard QCOW2 archives in tmpfs. Rotate four buffered and exact direct-output restores to fresh ext4 files with eight coroutines, including the same data sync in both timings.

Require median elapsed within 10%, worst direct elapsed within 1.5× the buffered median, median CPU within 25%, peak RSS below 256 MiB, no more than 5% extra allocated blocks, and a physical write counter advance for each restore. Before verification reads, require at most one host page resident in each direct output and at least 85% of the data resident in each buffered control. Compare size, SHA-256 and logical data/hole ranges; prove the original files unchanged. Repeat with the exact built options and after Clan activation.
