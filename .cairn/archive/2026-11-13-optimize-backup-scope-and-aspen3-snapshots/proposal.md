## Why

Backup scope includes reproducible Cargo output, while Aspen3's home snapshots retain about 285 GiB of old blocks. The desktop has no ZFS snapshots; its daily Borg job currently fails against /var/empty. RustFS's entire measured object snapshot history is only about 1.02 GiB, so reducing that recovery history is not justified by current storage use.

## What Changes

- Exclude home-level Cargo target directories and standard CACHEDIR.TAG-marked caches from general Borg backups while preserving untagged source/data directories.
- Apply the user's selected lean Aspen3 local policy: no 15-minute snapshots; retain 8 hourly, 7 daily, 4 weekly and 1 monthly snapshots.
- Preserve Borg schedules/retention, the dedicated Radicle backup and RustFS/database recovery policies.

## Impact

- Scope: repository configuration, focused behavioral verification, operator documentation and native Cairn records.
- Authorization: the user selected lean_snapshots after reviewing the reduced recent-rollback window. Changes are repository-only: no deployment, backup deletion, production backup run, dataset migration, or SSD recovery.
- Limits: current Borg failure and Aspen1 reachability are observed pre-existing issues, not repaired or hidden by this change. No live storage-reclamation claim is made.
