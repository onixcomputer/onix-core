# Workstation hardware

## Purpose

Keep Aspen3 usable without its external NVMe while preserving the backup-first recovery boundary and preventing application data from falling through to its internal filesystem.

## Requirements

### Requirement: External NVMe is optional for the workstation

r[onix.aspen3.nvme.optional] Aspen3 MUST boot and run unrelated workstation services without its external NVMe. The NVMe and its dependent storage services MUST be manual opt-in rather than boot-, path-access- or insertion-triggered. The existing UUID and contents MUST remain unchanged, and no automatic filesystem check or recovery may run.

#### Scenario: Drive is absent or deliberately offline

- GIVEN the external filesystem is not mounted
- WHEN the machine boots or its generation activates
- THEN the workstation reaches its ordinary running state without starting the storage group or waiting for its device
- AND filesystem recovery and RustFS cluster topology are unchanged

### Requirement: Storage initialization fails closed

r[onix.aspen3.nvme.fail_closed] Storage consumers and directory initialization MUST require the expected mounted ext4 UUID in writable, non-emergency state. Missing, incorrect or read-only storage MUST NOT receive application data or cause initialization on the underlying internal filesystem.

#### Scenario: Opt-in names an invalid backing filesystem

- GIVEN the expected filesystem is absent, a different filesystem occupies the mount point, or the volume is read-only
- WHEN the storage group is explicitly started
- THEN preparation and consumers do not write application data
- AND the underlying internal filesystem remains unchanged

#### Scenario: Expected writable storage is available

- GIVEN the expected ext4 filesystem is mounted writable
- WHEN the operator explicitly opts in
- THEN private service directories are prepared on that filesystem with their intended owners
- AND the storage consumers can start

### Requirement: Storage lifecycle follows the optional mount

r[onix.aspen3.nvme.lifecycle] The optional storage group MUST preserve client-before-backend shutdown ordering and stop its consumers on mount loss or explicit target shutdown. Explicit target shutdown MUST unmount the external filesystem after consumers stop.

#### Scenario: Storage is stopped or disconnected

- GIVEN the storage group was explicitly started
- WHEN its target is stopped or its mount disappears
- THEN its clients, provisioner and backend stop
- AND no application writes fall through to the internal filesystem

### Requirement: Compiler cache availability is not required for compilation

r[onix.aspen3.nvme.cache_optional] The managed compiler wrapper MUST execute the real compiler directly when the managed Kache daemon is inactive, without starting another daemon or creating cache state. Cargo settings and workspace-wrapper precedence MUST remain unchanged.

#### Scenario: Compile while the NVMe group is off

- GIVEN the managed Kache daemon is inactive
- WHEN Cargo invokes the managed wrapper
- THEN the real compiler produces the requested program with its original result and exit status
- AND no external or fallback cache directory is created
