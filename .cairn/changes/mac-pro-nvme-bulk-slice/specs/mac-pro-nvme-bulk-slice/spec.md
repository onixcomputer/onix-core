## ADDED Requirements

### Requirement: Give foreground reads headroom on the Mac Pro

r[onix.britton-mac-pro.nvme-bulk-slice] The Mac Pro MUST supply an opt-in `macprobulkio.slice` that caps aggregate read bandwidth on the Apple NVMe namespace backing root at 6,000,000,000 bytes per second. It MUST NOT cap writes, move existing workloads, or change the NVMe scheduler or read-ahead.

#### Scenario: Run a bulk reader alongside a foreground reader

- **GIVEN** a foreground reader in its normal unit and two disposable test files on the verified Apple NVMe root
- **WHEN** the operator launches the bulk reader in `macprobulkio.slice`
- **THEN** the kernel applies the read limit to the bulk reader and its descendants on the root namespace only
- **AND** the foreground reader completes more operations without a higher p99 or p99.9 while the background reader retains at least 80% of its median bandwidth in the qualified workload
