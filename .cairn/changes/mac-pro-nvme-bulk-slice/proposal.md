## Why

A saturated bulk reader leaves the Mac Pro's small direct reads completing at less than one-third of their requested rate. Changing the default NVMe scheduler did not improve loaded p99 latency. Let an operator leave headroom for foreground I/O without slowing jobs by default.

## What changes

Provide the opt-in `macprobulkio.slice` with a read bandwidth cap for the Apple NVMe namespace backing root. Leave the scheduler, read-ahead, write policy, other devices, and existing unit placement unchanged. Qualify the tradeoff before rolling out a generation via Clan from main.
