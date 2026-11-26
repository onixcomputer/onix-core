## Context

The external ext4 filesystem is identified by UUID a47086f0-54df-4a9e-afec-94d06ad7e41b at /mnt/usb4-nvme. It is currently unmounted after journal/transport failure, and the user requires a verified backup before metadata-writing recovery. Optional availability must not weaken that boundary.

## Decisions

1. Use a machine-local NixOS module and the standard systemd target/mount lifecycle. The drive and its consumers do not start at boot, on path access, or merely on insertion. An operator explicitly starts aspen3-usb-nvme.target after recovery.
2. Retain the filesystem identity, ext4 type and bounded device timeout; use noauto, nofail and noCheck rather than suppressing mount failures or changing data placement.
3. Require preparation and bind every storage consumer to the mount. Keep members static and put their startup dependencies on the explicit target, so generation activation does not treat them as newly enabled services. Order every local client after RustFS; stopping the target drains clients before the backend and then unmounts. Mount loss stops the group.
4. Preparation checks the real ext4 UUID and rw/non-emergency state in a pinned mount namespace before creating private service directories. Global boot tmpfiles must not initialize those directories. Reuse the services' configured paths and owners.
5. Kache's managed daemon remains its only lifecycle owner. When it is inactive, the compiler wrapper directly executes the real compiler, preserving exit status and Cargo workspace-wrapper precedence without creating cache state.
6. Preserve all RustFS endpoints, credentials, object data and unrelated services. Do not activate a full generation without reviewing its actual interruption plan.

## Verification Plan

- Exercise cold boot with no device, activation with the expected device present but storage still off, rejected absent/wrong/read-only mounts, successful explicit opt-in, private directory ownership and mount-loss/stop propagation in an isolated NixOS VM using the real policy module.
- Compile and execute a real Rust program through the production wrapper while storage is off; ensure no cache directories are created.
- Evaluate the actual Aspen3 configuration and preserve other fleet nodes' startup policy. Validate native Cairn gates and the reviewed live activation where authorized.
