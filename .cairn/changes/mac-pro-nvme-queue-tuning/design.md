## Placement

The existing `mac-pro-nvme-read-ahead` service already resolves the root partition by partuuid, rejects any device that is not the internal Apple NVMe behind `nvme-apple`, and writes `read_ahead_kb`. The queue policy belongs in that same unit so one verified device check covers both settings and the restore path stays in one place.

## Measurement

Two interleaved rounds on generation 181 / linux-asahi 7.3.7, `fio` 3.42 libaio, `--direct=1 --rw=randread --bs=4k --iodepth=32 --numjobs=8 --runtime=15 --time_based`, on a disposable 4 GiB file on the root ext4:

| Round | Scheduler | WBT (µs) | IOPS | p99 (µs) |
|---|---|---|---|---|
| A1 | `mq-deadline` | 2000 | 232,791 | 2,572,288 |
| B1 | `none` | 0 | 432,041 | 733,184 |
| A2 | `mq-deadline` | 2000 | 233,619 | 2,572,288 |
| B2 | `none` | 0 | 433,097 | 741,376 |

`none` reaches 1.85× the IOPS with 3.5× lower p99 and did not raise fio CPU materially. NVMe has no seek cost for the scheduler to reorder around, and every queue is already ordered by the device; writeback throttling on a fast local namespace supplies no competing device and only adds latency.

## Rollback and safety

The unit writes `none`/`0` only after the same partition-uuid and driver checks that gate read-ahead, and `preStop` restores `mq-deadline`/`2000` next to the existing `128` read-ahead restore. Reverting the commit removes both writes; the settings are runtime tunables and need no reboot. No `io.max`/`io.latency` policy, slice, or boot-path change is involved, so a rollback cannot strand the host.

## Ceiling

With `none` and WBT disabled the namespace is hardware-bound. `nr_requests` accepts at most 63 on this controller (writing 1023 returned `EINVAL`), so the block queue already matches the Apple NVMe's per-queue depth. Completion-affinity and merge trials did not beat the defaults at that depth: base (`rq_affinity=1`, `nomerges=0`) 433,130 IOPS / p99 741 µs; `rq_affinity=2` 429,644 / 758 µs; `nomerges=2` 433,270 / 733 µs; both 430,593 / 725 µs. Further random-read gains need the idle onboard 10GbE ports or a different device, not more queue policy.
