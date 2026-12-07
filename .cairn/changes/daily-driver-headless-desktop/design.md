# Design

## Tags

britton-desktop keeps every server and compute tag (`dev`, `omnibin`, `tenstorrent`, `prometheus`, `monitoring`, `homepage-server`, `traefik-desktop`, `static-test`, `static-demo`, `docker`, `llm-client`, `llm`, `password-manager`, `cross-compile`, `udev-rules`, `boot-partition-gc`, `ssd-optimization`, `perf-tuning`, `taskwarrior`, `initrd-ssh`, `remote-builders`, `backup`, `syncthing`, `thunderbolt-link`, `swarm-news`, `aspen-direct-stream`, `cloud-hypervisor-host`, `molten-raft-cohort-host`) and loses the ten GUI tags. No `hm-server` tag is added: britton-desktop's Home Manager profiles come from its machine-targeted `hm-desktop` instance in `inventory/core/users.ncl`, and `hm-server` would only re-import `base` and `dev`.

aspen3 loses `static-test`, `static-demo`, `homepage-server` and `aspen-direct-stream`. britton-desktop still serves the static and homepage instances. `inventory/tags/molten-raft-cohort.json` names `molten-vm-a3-1` on aspen3 as one of the three voters of the `production` cohort, and the `molten-raft-cohort-host` tag asserts each local guest's Cloud Hypervisor unit, so `cloud-hypervisor-host` and `molten-raft-cohort-host` stay; removing them would leave the cohort with two of three voters. `inventory/tags/aspen-direct-stream.json` still lists aspen3 as a peer of aspen1 and britton-desktop. Its symmetry assertion reads only the JSON, so evaluation is unaffected, but aspen3 no longer opens the port.

britton-air's `deploy.targetHost` moves to `root@100.70.100.40`, the tailnet address of `brittonrs-macbook-air`; `addresses.lan` stays the LAN fallback. The builder checks exclude britton-air by its LAN address only, which does not change.

## Leftover Home Manager GUI profiles

`hm-desktop` still assigns `noctalia`, `creative`, `social` and `media`, and `flake-outputs/_home-manager-checks.nix` asserts Noctalia and LibreWolf settings on britton-desktop's Home Manager user. Neither file is in this change's owned paths. Those profiles need three things the removed tags provided, so the host keeps them explicitly:

- `programs.dconf.enable` for the Niri profile's `dconf.settings` activation.
- `environment.pathsToLink` for `/share/applications` and `/share/xdg-desktop-portal`; Home Manager asserts this when a profile configures `xdg.portal` with `useUserPackages`.
- An `allowInsecurePredicate` with the creative tag's exact admissions. `nixpkgs.config` merges by attribute, so the RustFS modules' `permittedInsecurePackages = [ minio-client ]` replaces hermes-gateway's `olm-3.2.16` entry; the creative predicate had hidden that. The host predicate admits the same names plus every module-scoped `permittedInsecurePackages` entry, matching `pname-version` because the predicate receives mkDerivation attributes.

Moving `hm-desktop` to `base`, `dev`, `herdr`, `radicle`, `meshtop` (with `kache` from `hm-kache-fleet`) and pointing the GUI assertions in `_home-manager-checks.nix` at aspen3 removes all three.

## Memory

The host has 60 GiB of RAM.

- `boot.kernelParams` sets `zfs.zfs_arc_max=10737418240` (10 GiB). It applies at the next boot.
- `nix-daemon`'s `MemoryHigh` drops from 140G to 16G.
- `agents.slice` has `CPUWeight=50`, `IOWeight=50`, `MemoryHigh=32G`, `MemoryMax=40G`. `nix-daemon` and `herdr-kiln` (the Kiln-dispatched agent session) run in it, so builds and dispatched agents together cannot take more than 40G. The switch restarts `nix-daemon`; `herdr-kiln` sets `restartIfChanged = false` and moves into the slice at its next manual restart.
- `sshd`, `tailscaled`, `underclass` and `kiln-fleet` get `CPUWeight=200` and `MemoryLow` (256M, 256M, 1G, 1G). cgroup v2 caps a child's `memory.low` at its ancestors' protection, the same reason `user.slice` already has `MemoryLow`, so `system.slice` gets `MemoryLow=4G`.

Interactive agents in brittonr's user manager stay in `user.slice`; a system slice cannot be entered from a user manager without privilege.

## Cargo targets

`cargo-target-prune` matches `\( -name target -o -name .cargo-target \)` under `~/git` and under `~/.gemini/antigravity-cli/worktrees`, `~/.herdr/worktrees` and `~/.local/state/worktrees`. Every removal still needs `CACHEDIR.TAG` (Cargo writes it into every target directory it creates) and an idle window; targets under `~/git` must also be Git-ignored. The timer runs every six hours. When `zpool list -H -o capacity datapool` reports 85% or more, the idle windows shrink from 7 to 2 days (repositories, `~/.cargo-target`) and from 3 to 1 day (agent worktrees).

## GC units

`nix-cleanup-gcroots` runs a `writeShellApplication` script as root. Each `find` uses `-ignore_readdir_race`, skips absent directories, and captures stderr. If `find` fails and every message ends in `No such file or directory` or `Permission denied`, the script logs them and continues; any other message, or a failure with no message, makes the unit fail.

`docker-gc` orders itself after `docker.service` and `docker-prune.service` (the autoPrune unit on the same weekly schedule), holds `flock -n /run/docker-gc.lock`, and exits 0 with a log line when the lock is held or when the daemon answers `a prune operation is already running`. Other prune failures still fail the unit.

## Spec deltas

The `britton-desktop-dictation` requirement is removed: britton-desktop has no graphical session for Earwig. The open `install-agentaps-desktop-client` change still requires `agentaps` on britton-desktop; it must drop britton-desktop before it is archived.

## Verification

- `nickel export inventory/core/machines.ncl`.
- Evaluate the toplevel derivations of britton-desktop, aspen3 and britton-air.
- Build the `nixos-britton-desktop` and related flake checks that read britton-desktop, aspen3 or the builder inventory.
