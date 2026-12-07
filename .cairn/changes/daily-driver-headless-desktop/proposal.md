# Headless britton-desktop, slimmer aspen3, and GC unit repairs

## Why

aspen3 is now the daily driver. britton-desktop runs only server work: Kiln, Underclass, the Qwen3.8-27B P150x2 service, swarms, Radicle, RustFS, Kache, Molten VMs and Nix builds. It still carried the desktop stack (Niri greeter, PipeWire, portals, printing, DisplayLink, Earwig, gaming and creative tools), which cost memory and closure size on a host nobody sits at.

On its 60 GiB of RAM the host also ran out of memory headroom: the ZFS ARC was uncapped at 59.5 GiB, `nix-daemon` had a `MemoryHigh` of 140G, and agent workers and builds shared one undifferentiated pool with SSH, Tailscale, Underclass and Kiln. `datapool` reached 94% capacity, partly because `cargo-target-prune` never matched the `.cargo-target` directories agent worktrees create and never searched `~/.local/state/worktrees`.

Two fleet-wide timers fail routinely: `nix-cleanup-gcroots.service` exits 1 when an entry vanishes or a dangling root points somewhere root cannot stat, and `docker-gc.service` fails with `a prune operation is already running` because `virtualisation.docker.autoPrune` prunes on the same weekly schedule.

## What changes

- britton-desktop drops the `desktop`, `laptop-input`, `greeter`, `audio`, `pro-audio`, `xdg-portal`, `creative`, `gaming`, `printing` and `media` tags, the DisplayLink `evdi` module and `dlm` service, the tuigreet/Niri greeter command, Earwig, PipeWire Bluetooth tuning, `services.printing`, and GUI-only packages (`agentaps`, `librepods`, `opendeck`, `prismlauncher`, `nirius`, `displaylink`, the Kiln cockpit GUI).
- aspen3 drops `static-test`, `static-demo`, `homepage-server` and `aspen-direct-stream`; it keeps `cloud-hypervisor-host` and `molten-raft-cohort-host` because it hosts a production Raft voter.
- britton-air deploys over its Tailscale address `root@100.70.100.40`.
- britton-desktop caps the ZFS ARC at 10 GiB, lowers `nix-daemon`'s `MemoryHigh` to 16G, adds a bounded `agents.slice` for builds and the Kiln agent session, and protects `sshd`, `tailscaled`, `underclass` and `kiln-fleet` with `MemoryLow` and a higher `CPUWeight`.
- `cargo-target-prune` matches `target` and `.cargo-target`, also searches `~/.local/state/worktrees`, runs every six hours, and shortens its idle windows while `datapool` is at or above 85% capacity.
- `nix-cleanup-gcroots` and `docker-gc` run wrapped scripts that skip benign races and concurrent prunes and still fail on real errors.

## What does not change

- The Qwen P150x2 service, Kiln, Underclass, Radicle, RustFS, Kache, Molten cohort and every other headless service on britton-desktop.
- britton-desktop's Home Manager profile set (`hm-desktop` in `inventory/core/users.ncl`), which is outside this change's owned paths.
- Cargo target safeguards: every removal still requires `CACHEDIR.TAG`, and repository targets under `~/git` still require being Git-ignored.

## Risk

- The GUI Home Manager profiles still assigned to britton-desktop need dconf, portal links, and the insecure Electron/LibreWolf/libsoup/libolm admissions the creative tag used to provide; this change keeps them explicitly on the host until `hm-desktop` is slimmed.
- aspen3 no longer admits the aspen direct-stream UDP port, so the britton-desktop ↔ aspen3 and aspen1 ↔ aspen3 qualification runs need the tag back before they rerun.
- The ARC cap applies at the next boot. The switch restarts `nix-daemon` into `agents.slice`; `herdr-kiln` opts out of restart on switch and moves into the slice only when restarted by hand, which stops its dispatched agents.
