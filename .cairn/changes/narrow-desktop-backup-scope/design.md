## Context

The general Borg job `aspen1` is defined once in `modules/borgbackup-extras/default.nix` for every client of the `borgbackup` service. Its sources are `/etc/NetworkManager`, `/home`, `/var` and `/root`, without `--one-file-system`, so the desktop's ZFS dataset at `~/git` is included. It passes `--exclude-caches`, and the accepted requirement `onix.backup.scope` keeps untagged directories eligible even when they are named `target`.

The newest desktop archive (2026-11-21) contained, by original size: `~/git/OnixResearch` 396 GiB (233 GiB of it an untagged Cargo `lattice/target`), `~/git/workday-rs` 376 GiB (294 GiB of agent logs), `~/models` 179 GiB, experiment trees `mantle-cold-20261105` 129, `mantle-captured-git-20261108` 93, `onixos-5b0a980c-build-cache-transport` 71 and `scratch` 40 GiB, `/var/lib/cloud-hypervisor` 120 GiB (sparse), `/var/lib/radicle-backup` 49, `/var/lib/qwen38-p150x2` 31, `~/.rustup` 27 and `~/.elan` 8 GiB.

## Decisions

1. Desktop-only exclusions live in `machines/britton-desktop/backup-scope.nix`, which adds exact paths to the shared job's `exclude` list. List options merge, so the shared list and other machines stay unchanged.
2. Experiment trees and Cargo target directories that Cargo did not tag are marked with a standard `CACHEDIR.TAG` on the desktop instead of adding name rules. This keeps the rule in `onix.backup.scope` that names alone never exclude data. A tag is placed only on a Cargo target directory that holds `.rustc_info.json`, and only at the top-most untagged level.
3. `failOnWarnings = false` on the shared job. The NixOS script then ignores exit 1 and 100–127 and still fails on errors. Alternatives considered: excluding each volatile file that warns. That fixes only known files, and any new warning would again silently disable retention.
4. Agent logs (`.pi` directories), `~/git/datasets` and the sparse VM images stay in the backup. The operator did not select them.

## Risks

- Ignoring warnings can hide an unreadable file. The journal still records every warning line, and errors still fail the unit.
- A tag placed in a directory that later gains unique data excludes that data too. Tags are plain files that the operator can remove.

## Verification Plan

- Evaluate britton-desktop's and Aspen3's `aspen1` job: the desktop's exclusions are present and absent on Aspen3, `failOnWarnings` is false on both, and the generated script tolerates exit 1 but not exit 2.
- Run the generated `borgWrapper` against a stub `borg` returning 0, 1, 2 and 100.
- Run real Borg `create` and `list` over temporary data with the desktop's generated exclude file and `--exclude-caches`: excluded paths and tagged trees are absent, and other data is present and restores byte-identical.
- After deployment, compare the running job's exclude file and script with the evaluation, and record the first successful run when it happens.
