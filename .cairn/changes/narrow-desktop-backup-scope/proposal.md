## Why

Aspen1's root filesystem filled on 2026-11-22. PostgreSQL and niks3 failed with `No space left on device`, and the build farm refused work below its 100 GiB `--min-free`. The general Borg repositories on Aspen1 held 952 GiB, of which the desktop's held 679 GiB. Each desktop archive contained about 21.4M files and 2.2 TiB of original data, much of it re-downloadable or rebuildable.

Every archive since the repositories were created on 2026-11-17 kept the `.failed` suffix. Each run did finish, but Borg exited 1 on a harmless warning ("file changed while we backed it up", seen on Aspen3's Prometheus write-ahead log). The NixOS job's default `failOnWarnings = true` then stopped the script before the rename, prune and compact steps, so retention never ran.

## What Changes

- britton-desktop's general Borg job excludes `/home/brittonr/models`, `/home/brittonr/.rustup`, `/home/brittonr/.elan`, `/var/lib/radicle-backup` (Aspen1's own Borg repository) and `/var/lib/qwen38-p150x2`.
- Experiment and build trees on the desktop are excluded through standard `CACHEDIR.TAG` markers, which the shared `--exclude-caches` already honors. No name-based rule for them is added.
- General Borg clients stop failing on Borg warnings: the archive is renamed, and prune and compact run. Borg errors still fail the unit.

## Impact

- Scope: the shared `modules/borgbackup-extras` job (warning policy for all general clients), one desktop-only module, operator documentation and native Cairn records.
- Authorization: the operator approved the desktop exclusions, the warning policy, deleting the eight existing `.failed` archives on Aspen1 and deploying britton-desktop. Those archives were found to be complete backups and the operator re-approved deleting them after that correction. Backup timers stay enabled.
- Operator actions outside the repository (archive deletion, cache tags, deployment) are recorded as evidence, not claimed as repository behavior.
- Limits: no other machine's backup scope changes. Aspen3's next run re-uploads its full scope. Neither machine has an off-machine backup between the archive deletion and its next successful run.
