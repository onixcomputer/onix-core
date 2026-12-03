## Operator use

As a privileged operator, start the optional mount before writing files there:

```bash
scratch=/run/mac-pro-mmap-scratch
mount_unit=$(systemd-escape --path --suffix=mount "$scratch")
systemctl start "$mount_unit"
mountpoint -q "$scratch"
```

The root-owned mount allows traversal but not arbitrary file creation by unprivileged users. An operator can create a private subdirectory for a specific worker. It is volatile, non-executable, limited to 8 GiB and 4096 inodes, and not mounted at boot or switch. The limit is not preallocated. Copy out anything needed before stopping the mount.

To make a large file eligible for 32 MiB pages during the write, size it first, then write without truncating it. For an unused destination:

```bash
(set -e -o noclobber; umask 077; : > "$dst"
 truncate --reference="$src" "$dst"
 dd if="$src" of="$dst" bs=8M conv=notrunc status=none)
```

`huge=within_size` permits huge pages entirely within the file; partial extents and allocation pressure can still use base pages. This is for short-lived processes where first touch or repeated remapping is a material cost. The steady-state page-stride loop was slower with huge pages in the screen. Leave the existing RAM build workspace and long-lived, already-hot mappings alone unless their own workload qualifies.

## Qualification

Use private mount namespaces with the same size, ownership and execution restrictions for both arms. Rotate four comparisons for 1 and 2 GiB resident files. Verify full-content BLAKE3 parity and the actual `ShmemPmdMapped` per file. Require at least 90% huge coverage, at least 85% lower median first-touch time, at least 95% fewer minor faults, and at least 30% lower combined first-touch plus 24 page-stride passes. File materialization must stay within 10%, and a four-thread BLAKE3 scan within 5%, of the base-page medians. Test the exact built fstab before switching, then start and stop the installed optional mount and repeat the workload without changing global THP policy or boot and management inputs.
