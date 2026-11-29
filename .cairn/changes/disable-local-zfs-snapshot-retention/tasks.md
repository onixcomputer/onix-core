# Tasks

## Phase 1: Implement

- [x] [serial] Replace aspen3's auto-snapshot keep counts with `services.zfs.autoSnapshot.enable = lib.mkForce false` and drop the frequent-timer override. r[onix.backup.no_local_snapshots]
- [x] [serial] Add the same override to britton-desktop. r[onix.backup.no_local_snapshots]
- [x] [serial] Update the `onix.backup` spec: remove the lean local policy requirement, add the no-local-retention requirement. r[onix.backup.no_local_snapshots]

## Phase 2: Verify

- [ ] [serial] Evaluate both machines: option false, no `zfs-snapshot-*` units. r[onix.backup.no_local_snapshots]
- [ ] [serial] Stop and disable the running timers on both hosts; confirm none active. r[onix.backup.no_local_snapshots]
- [ ] [serial] Confirm no new `zfs-auto-snap_*` snapshot appears and record existing snapshot counts. r[onix.backup.no_local_snapshots]

## Phase 3: Publish

- [ ] [serial] Commit and push the configuration and spec change. r[onix.backup.no_local_snapshots]
