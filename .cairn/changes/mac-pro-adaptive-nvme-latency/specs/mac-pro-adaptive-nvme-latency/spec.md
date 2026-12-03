## ADDED Requirements

### Requirement: Protect a selected foreground workload without a fixed bulk cap

r[onix.britton-mac-pro.adaptive-nvme-latency] The Mac Pro MUST provide opt-in sibling slices with root-NVMe I/O latency targets of 750 µs for foreground work and 25 ms for bulk work. It MUST NOT impose a fixed bandwidth cap in those slices or change existing placement and queue policy.

#### Scenario: Use both slices under concurrent read load

- **GIVEN** a bulk reader and a foreground random reader on the verified internal Apple NVMe
- **WHEN** the operator starts them in the bulk and protected sibling slices
- **THEN** the kernel uses the two configured targets and foreground progress improves in the qualified mixed workload
- **AND** the bulk reader retains throughput both under qualified contention and when run alone
