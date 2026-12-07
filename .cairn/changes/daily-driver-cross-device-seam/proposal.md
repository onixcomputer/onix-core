## Why

brittonr moves between `aspen3` (Niri laptop), `britton-air` (macOS) and a
headless `britton-desktop` every day. The seams between them were rough:

- `aspen3` login spawned `nm-applet`, `blueman-applet`, Vesktop, Element, a
  `btop` terminal and a `journalctl -f` terminal, although Noctalia's bar
  already owns the Network and Bluetooth widgets.
- `ssh aspen3` used the LAN address `192.168.1.132`, and the generated
  `~/.ssh/tailscale_hosts` maps the bare names `aspen2` and `aspen3` to
  stale offline tailnet devices (`100.125.64.121`, `100.111.69.107`); the
  live devices are `aspen2-1` and `aspen3-1`. SSH had no keepalives and no
  multiplexing, so Wi-Fi roaming hung sessions and every hop paid a full
  handshake.
- `ssh-clipboard.service` on britton-desktop was in `start-limit-hit` with
  status 203/EXEC: `ssh-clipboard service install` canonicalizes its binary,
  so the tool-written unit named a garbage-collected
  `/nix/store/…-ssh-clipboard-0.2.11` path, and the peer bridge
  `~/.local/bin/ssh-clipboard` was a dangling link into an old
  `home-manager-files`. It also tried to start without a display.
- Shell shortcuts still pointed at the retired workflow
  (`nrs = sudo nixos-rebuild switch`, `cu = clan m update $hostname`), and
  `cc`/`copypath` only worked under Wayland.
- There was no one-command way to land in the same persistent Herdr session
  from any device, nor a fast daily health check.

## What Changes

- `startup.ncl`: drop `nm-applet`, `blueman-applet` and every unconditional
  app spawn; `startup.nix` drops the placeholders only they used.
- New `fleet.ncl`: the daily-driver hosts with their live Tailscale IPv4,
  route-independent host-key alias, and session account, plus
  `onix-doctor` thresholds.
- `ssh.ncl`/`ssh.nix`: `ServerAliveInterval 30`, `ServerAliveCountMax 3`,
  `ControlMaster auto`, `ControlPersist 10m`, `ControlPath
  ~/.ssh/control/%C` for every host (activation creates the 0700 directory);
  fleet hosts get `HostName` = their Tailscale IP and `HostKeyAlias` from
  `fleet.ncl`, ahead of `tailscale_hosts`.
- New `fleet-cli.nix` with `onix-doctor` (`--json`) and `fleet-attach`/`fx`.
- `ssh-clipboard.nix`: a drop-in for the tool-owned unit with a stable
  launcher `ExecStart`, a graphical-session start hook, exit-75 headless
  handling, an activation that seeds a missing or dangling bridge path, and
  a post-switch `reset-failed`/start inside graphical sessions.
- `shell.nix`/`shell-functions.ncl`: `owg`, `doc`, a Fish `od` abbreviation,
  cross-platform `cc`/`copypath` via `_clip_copy`, Fish completions for the
  fleet CLI; remove `nrs` and `cu`.
- `_nickel-home-checks.nix`: the SSH fixture check asserts the continuity
  defaults and every fleet host's route and host-key alias.

## Impact

- **Files**: `inventory/home-profiles/brittonr/base/{startup.ncl,startup.nix,
  fleet.ncl,ssh.ncl,ssh.nix,ssh-clipboard.nix,fleet-cli.nix,fleet-cli/*,
  shell.nix,shell-functions.ncl}`, `flake-outputs/_nickel-home-checks.nix`,
  this change.
- **Hosts**: every machine with the `base` profile (`hm-laptop`,
  `hm-server`, `britton-desktop`). `britton-air` does not import `base`
  (its Home Manager user gets only the `herdr` profile and
  `machines/britton-air/configuration.nix`), so it is unaffected until a
  follow-up wires `base` or the fleet CLI there; the scripts already
  support Darwin.
- **Risk**: `ControlMaster auto` shares one TCP connection per
  host/user/port for 10 minutes after the last session; `ssh -O exit HOST`
  drops it. Fleet `HostKeyAlias` values move host-key checking from the
  per-IP user `known_hosts` entries to the system `known_hosts` names and
  the Clan SSH CA (`@cert-authority *.clan,*.local`). The `od`
  abbreviation shadows coreutils `od` only at the Fish prompt.
- **Non-goals**: no change to `tailscale-ssh-sync`, the inventory, the
  ssh-clipboard package, its peer list, or `onix-deploy`. Rex 1.0.1 has no
  terminal attach command (its client is Rex.app), so `fx` attaches Herdr
  sessions.

## Affected Specs

- `cross-device-continuity`: lean compositor startup, SSH continuity, the
  ssh-clipboard service contract, the fleet CLI, and shell shortcuts.
