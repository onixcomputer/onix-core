## ADDED Requirements

### Requirement: Serve the internal Apple NVMe without scheduler overhead

r[onix.britton-mac-pro.nvme-queue] The Mac Pro MUST set the internal Apple NVMe queue scheduler to `none` and disable writeback throttling, with both values verified after they are written, and restore `mq-deadline` and 2000 µs when the unit stops. It MUST NOT change the device selection checks, read-ahead, storage slices, or boot path.

#### Scenario: Confirm the installed queue policy

- **GIVEN** the internal Apple NVMe behind `nvme-apple` carries the root partition
- **WHEN** the `mac-pro-nvme-read-ahead` unit has started
- **THEN** `/sys/block/<disk>/queue/scheduler` marks `none` as active and `wbt_lat_usec` reads `0`
- **AND** random 4 KiB reads at queue depth show at least the measured `none` throughput without new I/O errors

#### Scenario: Restore the previous policy on stop

- **GIVEN** the unit has applied `none` and `0`
- **WHEN** the service is stopped
- **THEN** the scheduler returns to `mq-deadline` and `wbt_lat_usec` to `2000`
