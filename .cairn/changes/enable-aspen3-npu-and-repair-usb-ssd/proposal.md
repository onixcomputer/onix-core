## Why

The user explicitly requests fixing Aspen3's NPU and external SSD. The1022:17f0 NPU initially lacked compatible XRT/XDNA userspace; the managed runtime and approved account policy are now admitted. The JMS583152d:0583 USB enclosure has historical protocol-71/UAS abort/reset/I/O errors despite a passing media SMART query. A later transport failure aborted the ext4 journal and forced emergency read-only mode after the initial bounded integrity check passed. The SSD is now safely offline following approved quiescence; link and filesystem recovery remain incomplete.

## What Changes

- Package version-matched official open-source XRT/NPU userspace and XDNA shim in onixpkgs, without replacing the kernel or flashing firmware; integrate the reviewed canonical package into Aspen3.
- Exercise a real bounded NPU operation as the normal user, not merely device enumeration or a CLI help command.
- Correlate SSD failures to the exact link and dependencies; apply only an evidence-backed software or physical repair. Do not assume disabling UAS or adding redundant autosuspend settings is a fix.
- Obtain explicit point-of-risk approval before service interruption, unmount/reconnect, firmware changes, source publication or writes to an isolated verification file. Never write raw user storage or format partitions.
- Verify the repaired SSD using bounded integrity I/O and fresh transport evidence, preserving data and prior mount identity.

## Impact

- **Scope**: Aspen3 and a reusable onixpkgs NPU runtime package. Parent owns onix-core integration and target changes; package implementation owns its package-local sources and lifecycle.
- **Risks**: XRT/plugin/kernel ABI mismatches, undocumented firmware requirements, data loss from resetting an active USB disk, and unrelated changes in a full-generation activation. No broad deployment or source publication is implied by a successful local build.
- **Verification**: Real package build, normal-user NPU query and operation, topology/power/quirk correlation, approved isolated filesystem integrity test, focused full-flake configuration evaluation and native Cairn gates/validation. Exact blockers and limits remain explicit.
