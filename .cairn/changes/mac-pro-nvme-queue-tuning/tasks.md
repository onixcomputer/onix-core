# Tasks

## 1. Implement and verify the queue policy

- [x] [serial] Write the `none` scheduler and disabled WBT into the verified read-ahead unit and check both values read back. r[onix.britton-mac-pro.nvme-queue]
  - `mac-pro-nvme-read-ahead` now writes `none` and `0` after the partition-uuid and `nvme-apple` checks, greps for the active `[none]` marker, and restores `mq-deadline`/`2000` in `preStop` beside the `128` read-ahead restore.

## 2. Deploy and replay the benchmark

- [x] [serial] Deploy the generation through Clan and replay the interleaved random-read benchmark on the installed unit. r[onix.britton-mac-pro.nvme-queue]
  - Generation 182 (`byivpsi…`) activated; unit active with `[none]` and `wbt_lat_usec=0`. Installed-state replay: 433,728 IOPS at p99 741 µs, matching the 432.0k/433.1k pre-deploy rounds and 1.86× the 232.8k/233.6k `mq-deadline` rounds (p99 2.57 ms).
  - Stop/start rehearsed: stop restored `mq-deadline` active with WBT 2000; start reapplied `[none]`/0 with read-ahead 4096.
