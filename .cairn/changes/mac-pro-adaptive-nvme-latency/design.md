## Placement

`macprostorage-latency.slice` and `macprostorage-bulk.slice` are siblings under `macprostorage.slice`. Set `IODeviceLatencyTargetSec` on the whole Apple root NVMe namespace (the verified platform by-path alias). Use 750 µs for the protected group and 25 ms for the bulk peer. Higher target means lower protection. Neither slice has an `io.max` bandwidth cap. The kernel feedback target is not a latency bound or an I/O priority for other cgroups.

From a privileged shell, use `systemd-run --scope --slice=macprostorage-latency.slice -- <foreground-command>` for interactive I/O and `systemd-run --scope --slice=macprostorage-bulk.slice -- <bulk-command>` for its competing bulk job. Opt both workloads into this hierarchy; a job outside it is not the bulk peer of a protected job. Use the existing fixed-cap `macprobulkio.slice` when a hard ceiling matters instead.

## Qualification

Use disposable files on the verified root partition. Compare oversubscribed direct libaio reads (1 MiB at depth 16 in bulk; 16 KiB at depth 1 with a requested 2,500 IOPS in foreground) in rotated trials. Require at least twice the baseline foreground IOPS, at least 5% lower foreground p99, no worse p99.9, and at least 80% of concurrent bulk bandwidth. Verify actual `io.latency` values. Repeat using the installed sibling slices; also require at least 95% of unrestricted standalone bulk bandwidth when no foreground job runs. Verify unchanged kernel, storage policy, health, pinned management, and the retained boot slot after the Clan switch.
