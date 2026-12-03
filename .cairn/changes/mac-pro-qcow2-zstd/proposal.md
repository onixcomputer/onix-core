## Why

The M2 Ultra converts sparse raw archives to QCOW2 much faster with native Zstandard than with zlib. The default 64 KiB Zstandard layout regressed one restore fixture; 128 KiB clusters met both conversion and restore gates without materially increasing allocated bytes.

## What changes

Expose the locked ARM64 `qemu-img` from `qemu-utils` and a host-local QCOW2 option file for offline archive creation. Nothing starts a hypervisor, mounts or touches a disk device, or changes the system profile, existing archive formats, services, kernel, or boot settings.
