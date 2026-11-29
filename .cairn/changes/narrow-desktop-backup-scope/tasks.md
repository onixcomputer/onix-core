## Phase 1: Establish scope

- [x] [serial] Measure Aspen1's storage, the repositories' archives and the desktop archive's contents by directory; obtain the operator's choices after correcting the `.failed` finding. r[onix.backup.desktop_scope] r[onix.backup.warning_tolerance]

## Phase 2: Implement

- [x] [serial] Add the desktop-only exclusions in `machines/britton-desktop/backup-scope.nix` and import it from the desktop configuration. r[onix.backup.desktop_scope]
- [x] [serial] Stop general Borg jobs from failing on warnings while errors still fail. r[onix.backup.warning_tolerance]

## Phase 3: Verify and record

- [x] [serial] Evaluate the desktop and Aspen3 jobs, exercise the generated warning handling, and run an isolated Borg create/list/extract check with the desktop's exclusions and cache tags. r[onix.backup.desktop_scope] r[onix.backup.warning_tolerance]
- [x] [serial] Apply the evaluated job to the running desktop without shipping unrelated pending work: a full switch of the working tree would also deploy pending swarm-news and kiln-fleet changes, so the job's ExecStart is overridden at runtime with the evaluated script, which is GC-rooted. Confirm the running ExecStart and record the archive deletion, cache tags and override as operator evidence. r[onix.backup.desktop_scope]
- [ ] [serial] At the next full britton-desktop deploy, confirm the declarative job equals the override, then remove `/run/systemd/system/borgbackup-job-aspen1.service.d/backup-scope.conf` and the GC root `/nix/var/nix/gcroots/borg-backup-scope-20261122`. r[onix.backup.desktop_scope]
