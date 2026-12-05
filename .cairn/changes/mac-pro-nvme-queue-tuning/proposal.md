## Why

The internal Apple NVMe boots with the `mq-deadline` scheduler active and writeback throttling armed at 2000 µs. That queue policy costs roughly half the random-read throughput on the live Asahi 7.3.7 kernel: two interleaved libaio trials of 4 KiB random reads (depth 32, eight jobs, 15 s each) measured 232,791 and 233,619 IOPS with p99 2.57 ms under `mq-deadline`/WBT, against 432,041 and 433,097 IOPS with p99 0.73–0.74 ms under `none`/WBT disabled.

## What changes

Extend the existing `mac-pro-nvme-read-ahead` oneshot so it also selects the `none` scheduler and disables writeback throttling on the verified root `nvme-apple` namespace, verifying both values after writing them. Stop restores `mq-deadline` and 2000 µs alongside the existing read-ahead restore. Read-ahead, storage slices, boot slots, and device permissions do not change.
