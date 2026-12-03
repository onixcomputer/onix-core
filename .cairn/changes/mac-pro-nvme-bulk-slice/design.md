## Placement

Set `IOReadBandwidthMax` on a top-level slice and use the whole namespace's stable platform symlink, verified to back the configured Apple NVMe root. The kernel's `io.max` limits aggregate reads in that slice to 6,000,000,000 bytes per second. There is no write or IOPS cap. No existing unit joins the slice; the CPU-only slice and default NVMe queue settings are unchanged.

From a privileged shell, put deferrable bulk readers in the slice with `systemd-run --scope --slice=macprobulkio.slice -- <command>`. Use the normal slice to maximize standalone read throughput. Recheck the NVMe alias if the kernel or device layout changes.

## Qualification

Use disposable files on the verified root filesystem. After fixture creation, the tests are read-only and use direct libaio: a depth-16, 1 MiB sequential background reader competes with a depth-1, 16 KiB random foreground reader requesting 2,500 IOPS. Change only the background cgroup. Use foreground total latency percentiles and completed IOPS from `fio`, and measure bytes per wall time from the background cgroup's `io.stat` during the concurrent read window.

After screening, require fresh paired trials to at least double the foreground median IOPS, lower its median p99 by at least 5%, not raise its median p99.9, and retain at least 80% of median bulk throughput. Check `io.max` against the verified root disk and confirm writes stay unlimited. Repeat on the installed slice. Verify pinned SSH, the running boot ID, the previous boot payload, unchanged queue settings, and clean device and ext4 health.
