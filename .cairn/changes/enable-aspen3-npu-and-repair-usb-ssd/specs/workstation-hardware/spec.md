## ADDED Requirements

### Requirement: NPU userspace matches the installed hardware interface

r[onix.aspen3.npu.runtime] Aspen3 MUST provide a real version-matched XRT/NPU userspace and XDNA plugin through reusable onixpkgs packaging, without silently replacing the kernel, firmware or license terms. Runtime discovery MUST use the package's actual libraries and plugin rather than a fake fallback or a global library-path override.

#### Scenario: Runtime package is installed

- GIVEN the existing amdxdna-bound1022:17f0 device
- WHEN the packaged tools initialize the runtime
- THEN the real XDNA plugin and compatible XRT components load
- AND unrelated GPU/CPU services and firmware remain unchanged
- AND the explicitly approved256MiB memory-lock allowance is scoped to brittonr without granting capabilities or changing other accounts' limits

### Requirement: NPU operation is proven beyond enumeration

r[onix.aspen3.npu.execution] NPU verification MUST include a bounded real hardware operation as the intended normal user, with actual success criteria and any power-mode change recorded. A CLI build/help result or enumerated device alone MUST NOT be reported as working compute.

#### Scenario: Functional verification is performed

- GIVEN compatible runtime components and existing device access
- WHEN a bounded official verification operation runs
- THEN its actual hardware result is checked
- AND required power-mode changes are disclosed and restored

### Requirement: SSD transport repair preserves data and service availability

r[onix.aspen3.usbssd.repair] The SSD repair MUST correlate failures to the exact device/link and MUST obtain explicit approval before interrupting services, unmounting/reconnecting, resetting or flashing hardware. It MUST preserve user data and mount identity and MUST NOT hide protocol errors with an unsupported UAS or power workaround.

#### Scenario: Active storage needs interruption

- GIVEN a mounted user filesystem and identified dependent services
- WHEN a repair requires stopping or disconnecting that storage
- THEN the exact target, affected services and action are approved first
- AND the filesystem is quiesced safely before the action

#### Scenario: A later transport fault aborts the filesystem journal

- GIVEN transport errors recur after a bounded integrity check and the kernel protects the filesystem with emergency read-only mode
- WHEN recovery is planned
- THEN the earlier successful check remains historical evidence rather than a lasting repair claim
- AND approved containment stops storage clients before the backend and safely unmounts the original filesystem
- AND a separately approved offline read-only diagnostic MUST skip journal replay and metadata changes and MUST disclose that unreplayed transactions limit interpretation
- AND metadata-writing recovery requires an explicit backup/recovery decision and fresh approval on an unmounted filesystem with stable connectivity
- AND when the user chooses backup-first, journal replay and repair remain blocked until the pre-recovery backup is verified
- AND recovery MUST NOT force a mounted filesystem writable or substitute a blind reset or UAS quirk for the unresolved fault

### Requirement: Storage proof exercises integrity rather than media metadata alone

r[onix.aspen3.usbssd.integrity] Post-repair verification MUST use approved isolated bounded filesystem I/O with data-integrity checks and new transport observations. A passing SMART query, mounted filesystem or quiet idle interval alone MUST NOT be called a repaired link. Verification MUST NOT overwrite existing user files or write raw storage.

#### Scenario: Approved isolated I/O is verified

- GIVEN the intended filesystem is mounted with its original identity
- WHEN the isolated temporary-file verification runs
- THEN written and read data checksums match after synchronization
- AND only the verification file is removed
- AND new transport/filesystem errors or remaining uncertainty are reported explicitly
