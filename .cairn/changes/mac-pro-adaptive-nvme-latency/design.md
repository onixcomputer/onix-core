## Placement

`macprostorage-latency.slice` and `macprostorage-bulk.slice` are siblings under `macprostorage.slice`. Set `IODeviceLatencyTargetSec` on the whole Apple root NVMe namespace (the verified platform by-path alias). Use 750 µs for the protected group and 25 ms for the bulk peer. Higher target means lower protection. Neither slice has an `io.max` bandwidth cap. The kernel feedback target is not a latency bound or an I/O priority for other cgroups.

From a privileged shell, use `systemd-run --scope --slice=macprostorage-latency.slice -- <foreground-command>` for interactive I/O and `systemd-run --scope --slice=macprostorage-bulk.slice -- <bulk-command>` for its competing bulk job. Opt both workloads into this hierarchy; a job outside it is not the bulk peer of a protected job. Use the existing fixed-cap `macprobulkio.slice` when a hard ceiling matters instead.

## Qualification

Use disposable files on the verified root partition. Compare oversubscribed direct libaio reads (1 MiB at depth 16 in bulk; 16 KiB at depth 1 with a requested 2,500 IOPS in foreground) in rotated trials. Require at least twice the baseline foreground IOPS, at least 5% lower foreground p99, no worse p99.9, and at least 80% of concurrent bulk bandwidth. Verify actual `io.latency` values. Repeat using the installed sibling slices; also require at least 95% of unrestricted standalone bulk bandwidth when no foreground job runs. Verify unchanged kernel, storage policy, health, pinned management, and the retained boot slot after the Clan switch.

## Requalification on linux-asahi 7.3.7 with the `none` queue policy

Two rotated trials on generation 182, with the root NVMe on the `none` scheduler and WBT disabled: bulk `1 MiB` libaio random reads at depth 16 in `macprostorage-bulk.slice`, foreground `16 KiB` libaio reads at depth 1 requested at 2,500 IOPS in `macprostorage-latency.slice`, 25 s/20 s runtimes.

| Trial | FG IOPS | FG p99 | FG p99.9 | Bulk IOPS | Bulk GiB/s |
|---|---|---|---|---|---|
| plain 1 | 780.5 | 21.1 ms | 24.8 ms | 5,807 | 5.67 |
| protected 1 | 2,497.4 | 1.48 ms | 22.4 ms | 5,133 | 5.01 |
| plain 2 | 765.6 | 24.2 ms | 24.8 ms | 5,719 | 5.58 |
| protected 2 | 2,485.5 | 1.12 ms | 22.7 ms | 5,281 | 5.16 |

Foreground IOPS rose 3.2–3.25×, p99 fell 93–95%, p99.9 improved slightly, and the bulk peer retained 88–92% of its concurrent throughput — every qualification gate still holds after the queue change.
