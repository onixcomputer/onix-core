## Phase 1: Implementation

- [x] [parallel] Pin compatible gRPC and Niks3 sources and build against the existing Nix fork. r[onix.build_farm.abi]
- [x] [parallel] Implement node, balancer, client, and offline PKI roles. r[onix.build_farm.authentication]
- [x] [serial] Migrate managed routing and admit two non-recursive workers. r[onix.build_farm.topology]
- [x] [serial] Enable bounded automatic farm publication without draining maintenance queues. r[onix.build_farm.publication]
- [x] [serial] Exercise authenticated scheduling, cache reuse, and denied access; validate configuration and record evidence. r[onix.build_farm.verification]

## Phase 2: Production deployment

- [x] [serial] Inspect live host access and deployment controls. r[onix.build_farm.verification]
- [ ] [serial] Back up Niks3 metadata before the server migration. r[onix.build_farm.publication]
- [x] [serial] Generate production CA, worker, balancer, and client certificates. r[onix.build_farm.authentication]
- [ ] [serial] Deploy Aspen1 and verify cache, scheduler, worker, and ingress health. r[onix.build_farm.topology]
- [ ] [serial] Deploy Aspen2 and verify worker registration. r[onix.build_farm.topology]
- [ ] [serial] Deploy all three clients after both workers are healthy. r[onix.build_farm.topology]
- [ ] [serial] Exercise live scheduling, signed retrieval, and cache reuse. r[onix.build_farm.verification]
- [x] [serial] Record production evidence and validate Cairn. r[onix.build_farm.verification]

## Phase 3: Deployment preparation

- [x] [serial] Pin client ingress name resolution to the Tailnet address and exercise generated hosts files with libc. r[onix.build_farm.topology]
- [x] [serial] Prebuild all five deployment closures with the generated credentials. r[onix.build_farm.verification]
- [x] [serial] Replace `britton-fw` with the already-admitted Bonsai client and retire the unused credential. r[onix.build_farm.authentication]

Production activation remains blocked on Aspen1 SSH recovery and its pre-upgrade database backup. No live machine was switched.

All five deployment closures are built: Aspen1, Aspen2, Aspen3, Bonsai, and britton-desktop. The three desktop Tenstorrent compatibility repairs pass their package checks and host-only smoke checks. The desktop kernel was built on Aspen2 and imported without changing either running system. The actual pre-upgrade backup invocation still fails before SSH authentication on Aspen1. Exact derivations, errors, source recovery, and successful output paths are recorded in `deployment-evidence.json`.

## Phase 4: Authorized deployment blocker repair

- [ ] [parallel] Recover Aspen1 administrative access without bypassing host authentication. r[onix.build_farm.verification]
- [x] [parallel] Rebase fetch-queue diagnostics onto the pinned TT-Metal SDK without removing diagnostics. r[onix.build_farm.verification]
- [x] [parallel] Migrate RWKV tensor construction to the pinned SDK without changing tensor semantics. r[onix.build_farm.verification]
- [x] [parallel] Migrate llama.cpp Metalium headers and APIs while preserving Blackhole support. r[onix.build_farm.verification]
- [ ] [serial] Verify repaired packages and desktop closure, then complete the staged rollout and live acceptance checks. r[onix.build_farm.verification]

## Phase 5: Workstation build routing repair, 2026-11-17

- [x] [serial] Separate the default build-hook failure from package compilation using a real local-only minecraft-rs game build and launcher help/dry-run. r[onix.build_farm.verification]
- [x] [serial] Bound generated authenticated builder URIs without weakening private-CA or per-client identity enforcement; the focused six-machine check passes. r[onix.build_farm.authentication]
- [x] [serial] Verify generated client routing and runtime credential boundaries, then exercise the actual build hook after explicitly approved scoped workstation activation. r[onix.build_farm.verification]
- [x] [serial] Review Aspen1 capacity recovery and obtain explicit approval before runtime changes; retain blocked live acceptance when capacity restoration is deferred. r[onix.build_farm.verification]

The original default game build failed before compilation because the gRPC URL exceeds Nix's lock-filename limit. The same unmodified game package built with command-local local-builder/public-substituter overrides; its installed launcher help and dry-run exited zero. Receipts are retained under `build-routing-2026-11-17/`. Read-only runtime inspection also found that Aspen1 is online but PostgreSQL cannot create its configuration symlink (`ENOSPC`); niks3 socket activation is consequently failed. No cleanup or service change is authorized by this evidence alone.

At the initial checkpoint, the user kept the 5% ext4 reserve and deferred capacity restoration, while approving service recovery only after sufficient space existed and approving selected workstation routing activation. The reviewed routing and root-only aliases were activated on britton-desktop, with originals retained under `/var/lib/onix-nix-routing/2026-11-17`; no daemon restart or full system switch occurred. A fresh remote-only derivation passed lock creation and reached the configured authenticated gRPC service, but its Niks3 pending-closure request was refused by the then-unavailable cache. That original failed comparison is retained unchanged in `build-routing-2026-11-17/final-review.json`.

- [x] [serial] Obtain explicit approval for the three named Borg repositories, remove only their existing histories and repository metadata, and preserve their empty directories, ownership, permissions and backup policy. r[onix.build_farm.verification]
- [x] [serial] Verify reclaimed capacity before recovering only the previously approved PostgreSQL/niks3 units; keep the ext4 reserve and maintenance upload admission unchanged. r[onix.build_farm.publication]
- [x] [serial] Rerun the original failed derivation with local builds, substitution and fallback disabled, observe actual Aspen1 execution and returned output, and verify its exact bytes. r[onix.build_farm.verification]

The subsequent user-approved backup removal reduced `/var/lib/borg` from approximately 1,007 GiB to 28 KiB and restored approximately 1,007 GiB of available capacity. PostgreSQL, niks3.service and niks3.socket are active again; both maintenance-upload units remain inactive. The same failed remote-only derivation then built on Aspen1 and returned its output in 7.22 seconds. Receipts are `build-routing-2026-11-17/approved-backup-removal.json` and `build-routing-2026-11-17/post-capacity-recovery.json`. Backup timers/configuration remain enabled; empty repositories may need client-side initialization. Full fleet rollout and failover remain outside this scoped repair.
