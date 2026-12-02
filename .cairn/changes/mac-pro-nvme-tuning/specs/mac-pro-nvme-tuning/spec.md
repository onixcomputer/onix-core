## ADDED Requirements

### Requirement: Internal NVMe read-ahead is qualified and reversible

r[onix.britton-mac-pro.nvme-read-ahead] The Mac Pro MUST apply the qualified 4096 KiB read-ahead only to the Apple NVMe disk backing its configured root. Stopping or removing the unit MUST restore the 128 KiB kernel default if the unit still owns the active setting. The scheduler, other block devices, running kernel and management interfaces MUST remain unchanged.

#### Scenario: Qualify and activate the storage policy

- **GIVEN** cold checksummed model reads and the competing read workload use disposable files on the verified root disk
- **WHEN** the chosen arm passes the latency and bandwidth margins and the new Clan generation activates
- **THEN** the read-ahead readback is 4096 KiB for the internal root disk only
- **AND** the default scheduler, management reachability and recovery payloads stay intact
- **AND** stopping the unit returns the read-ahead to the kernel's 128 KiB default
