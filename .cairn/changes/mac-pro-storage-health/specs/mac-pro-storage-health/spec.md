## ADDED Requirements

### Requirement: On-demand storage health for the internal Apple NVMe

r[onix.britton-mac-pro.storage-health] The Mac Pro MUST expose a root-only `mac-pro-storage-health` command that reports the controller-wide NVMe SMART log and the ext4 root error count in JSON. It MUST verify the mounted root is the configured ext4 partition on internal Apple NVMe, MUST fail on an unexpected device or unavailable readings, and MUST NOT install a background job or initiate maintenance.

#### Scenario: Read the live root storage snapshot

- **GIVEN** the configured ext4 root is mounted on an Apple NVMe namespace and its controller can return SMART
- **WHEN** a root operator runs the command without arguments
- **THEN** the report names the mounted root partition and its controller and includes the filesystem error count and the controller's SMART fields

#### Scenario: Refuse another target or an unavailable reading

- **GIVEN** an unprivileged caller, an argument naming another target, an unexpected root, or an unavailable health reading
- **WHEN** the command is invoked
- **THEN** it exits unsuccessfully rather than producing a healthy snapshot
