## Use

Run `mac-pro-burst-run COMMAND [ARG...]` on the Mac Pro. It executes the pinned `uclampset -m 768` and does not alter identity, affinity, or the utilization ceiling. The hint is inherited by child tasks; it can use more power while the workload is runnable. It is not a fixed frequency or a request to boost other processes.

Combine it with the existing performance-core slice when appropriate:

```bash
systemd-run --scope --slice=macproperformance.slice -- mac-pro-burst-run COMMAND [ARG...]
```

## Qualification

Hash an 8 MiB tmpfs file after 100 ms idle intervals on performance cores 8 and 20. Read back each worker's CPU mask and clamp, and verify every digest. Compare four rotated blocks with 16 samples per core and floor. Choose the lowest floor with at least 15% lower median and no p95 regression on either core. Verify that the installed launcher retains the caller's maximum clamp and returns the command's status. Repeat the latency comparison and verify unchanged host policy and rollback after the Clan switch.
