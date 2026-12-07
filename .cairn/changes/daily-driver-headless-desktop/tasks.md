# Tasks

## Phase 1: Implement

- [x] [serial] Remove the ten GUI tags from britton-desktop in `inventory/core/machines.ncl` and the greeter, DisplayLink, Earwig, PipeWire Bluetooth, printing and GUI-only package configuration from `machines/britton-desktop/configuration.nix`. r[onix.headless_desktop.tags]
- [x] [serial] Remove `static-test`, `static-demo`, `homepage-server` and `aspen-direct-stream` from aspen3, keeping the cohort host tags. r[onix.headless_desktop.aspen3_tags]
- [x] [serial] Point britton-air's deploy target at `root@100.70.100.40`. r[onix.headless_desktop.air_target]
- [x] [serial] Cap the ZFS ARC, lower `nix-daemon`'s `MemoryHigh`, add `agents.slice`, and protect the control-plane units. r[onix.headless_desktop.memory]
- [x] [serial] Extend `cargo-target-prune` to `.cargo-target` and `~/.local/state/worktrees`, add the datapool pressure windows, and run it every six hours. r[onix.headless_desktop.cargo_targets]
- [x] [serial] Wrap `nix-cleanup-gcroots` and `docker-gc` in scripts that skip benign races and concurrent prunes. r[onix.headless_desktop.gc_units]

## Phase 2: Verify

- [x] [serial] Export `inventory/core/machines.ncl` with Nickel. r[onix.headless_desktop.tags] r[onix.headless_desktop.aspen3_tags] r[onix.headless_desktop.air_target]
- [x] [serial] Evaluate the britton-desktop, aspen3 and britton-air toplevel derivations. r[onix.headless_desktop.tags] r[onix.headless_desktop.memory] r[onix.headless_desktop.gc_units]
- [x] [serial] Build the flake checks that read britton-desktop, aspen3 or the builder inventory. r[onix.headless_desktop.tags] r[onix.headless_desktop.air_target]

## Phase 3: Follow-through

- [ ] [serial] Move `hm-desktop` in `inventory/core/users.ncl` to headless profiles, repoint the britton-desktop GUI assertions in `_home-manager-checks.nix` to aspen3, and drop the host's dconf, portal-link and insecure-package glue. r[onix.headless_desktop.tags]
- [ ] [serial] Deploy britton-desktop with `onix-deploy`, reboot for the ARC cap, and confirm `nix-daemon` and `herdr-kiln` run in `agents.slice`. r[onix.headless_desktop.memory]
- [ ] [serial] Run `cargo-target-prune`, `nix-cleanup-gcroots` and `docker-gc` on the host and record their exit status and reclaimed space. r[onix.headless_desktop.cargo_targets] r[onix.headless_desktop.gc_units]
