# Headless desktop and GC Specification Delta

## ADDED Requirements

### Requirement: britton-desktop is a headless server

r[onix.headless_desktop.tags] britton-desktop MUST NOT carry the `desktop`, `laptop-input`, `greeter`, `audio`, `pro-audio`, `xdg-portal`, `creative`, `gaming`, `printing` or `media` tags, and MUST NOT configure a greeter session, DisplayLink, Earwig or printing. It MUST keep its server and compute tags and services.

#### Scenario: britton-desktop is evaluated

- GIVEN the machine inventory and britton-desktop's configuration
- WHEN its NixOS configuration evaluates
- THEN none of the ten GUI tags is assigned
- AND no `greetd`, `dlm`, `printing` or Earwig service is configured
- AND the Qwen P150x2, Kiln, Underclass and Radicle services remain configured

### Requirement: aspen3 carries no shared server bloat

r[onix.headless_desktop.aspen3_tags] aspen3 MUST NOT carry the `static-test`, `static-demo`, `homepage-server` or `aspen-direct-stream` tags. It MUST keep `cloud-hypervisor-host` and `molten-raft-cohort-host` while it hosts a production Raft cohort voter.

### Requirement: britton-air deploys over the tailnet

r[onix.headless_desktop.air_target] britton-air's deploy target MUST be its Tailscale address `root@100.70.100.40`.

### Requirement: britton-desktop memory is bounded

r[onix.headless_desktop.memory] britton-desktop MUST cap the ZFS ARC at 10 GiB, cap `nix-daemon` at `MemoryHigh=16G`, run builds and the Kiln agent session in an `agents.slice` limited to `MemoryHigh=32G` and `MemoryMax=40G` with `CPUWeight=50` and `IOWeight=50`, and give `sshd`, `tailscaled`, `underclass` and `kiln-fleet` a nonzero `MemoryLow` under a protected `system.slice` and a `CPUWeight` above the default.

#### Scenario: Builds and agents saturate memory

- GIVEN builds and dispatched agents demand more than 40 GiB
- WHEN the kernel enforces `agents.slice`
- THEN those processes are reclaimed or killed within the slice
- AND SSH, Tailscale, Underclass and Kiln keep their protected memory

### Requirement: Agent worktree build output is pruned

r[onix.headless_desktop.cargo_targets] Stale-target cleanup MUST consider directories named `target` or `.cargo-target` under `~/git`, `~/.gemini/antigravity-cli/worktrees`, `~/.herdr/worktrees` and `~/.local/state/worktrees`, MUST remove only directories containing `CACHEDIR.TAG` with no file modified inside the idle window, and MUST require repository targets under `~/git` to be Git-ignored.

#### Scenario: datapool is under pressure

- GIVEN `datapool` reports 85% capacity or more
- WHEN cleanup runs
- THEN the idle windows shrink to 2 days for repository and shared targets and 1 day for worktree targets
- AND the cleanup timer fires at least every six hours

### Requirement: GC units tolerate benign races

r[onix.headless_desktop.gc_units] `nix-cleanup-gcroots` MUST succeed when its only `find` errors are vanished or unreadable entries and MUST fail on any other error. `docker-gc` MUST serialize its runs with `/run/docker-gc.lock`, order after `docker-prune.service`, and succeed without pruning when another prune is running, while failing on other prune errors.

#### Scenario: Weekly prunes coincide

- GIVEN `docker-prune.service` and `docker-gc.service` fire together
- WHEN the daemon reports `a prune operation is already running`
- THEN `docker-gc.service` logs the skip and exits 0
