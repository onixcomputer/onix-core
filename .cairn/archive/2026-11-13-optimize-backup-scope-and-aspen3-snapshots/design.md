## Context

General Borg clients inherit /home, /var and /root backup roots from modules/borgbackup-extras. Their current exclusion list omits /home/*/.cargo-target and its isolated variants; the desktop target dataset uses about 1.24 TiB. Repository-local Cargo output can be safely identified by its standard CACHEDIR.TAG signature rather than excluding every directory called target.

Clan enables ZFS snapshot timers implicitly. Aspen3 explicitly opts only its home dataset into automatic snapshots. The inherited policy is 4 frequent, 24 hourly, 7 daily, 4 weekly and 1 monthly. Live usedbysnapshots is 306520600576 bytes; snapshot count is not a full-copy count or a direct reclaim estimate.

## Decisions

1. Reuse the general Borg client's existing exclusion list for the canonical home-level Cargo target tree and .cargo-target-* variants. Add Borg's --exclude-caches to honor valid CACHEDIR.TAG markers without relying on arbitrary directory names. Do not alter source roots, credentials, compression, scheduling, retention, or the dedicated Radicle job.
2. Set services.zfs.autoSnapshot explicitly inside Aspen3's existing machine configuration: frequent 0, hourly 8, daily 7, weekly 4, monthly 1. Explicitly disable systemd.timers.zfs-snapshot-frequent: the pinned NixOS module still generates it for a zero keep count, as exposed by the generated-unit check. Keep dataset eligibility and every other machine's policy unchanged. Disabling the frequent timer does not delete existing frequent snapshots; hourly retention converges on subsequent timer runs after a separately authorized deployment.
3. Do not reduce the daily off-machine Borg schedule, RustFS's 14-day history or database history. The measured object history is small; unbounded uploaded database history and the desktop Borg /var/empty failure are recorded observations, not extra implementation scope.
4. Do not deploy or prune. Do not access, mount, repair or migrate Aspen3's external SSD. All behavior checks use temporary local data and configuration evaluation.

## Verification Plan

- Evaluate real generated Borg jobs for every backup-tagged client and Aspen3's generated snapshot timers; check unaffected schedules, retention and dedicated Radicle isolation.
- Exercise the installed Borg CLI against an isolated temporary repository: canonical/variant Cargo targets and valid tagged caches are excluded, while source data, untagged target directories and invalid cache markers survive a real create/list/extract round trip.
- Validate native Cairn proposal/design/tasks gates and repository artifacts with the canonical local source and policy.
