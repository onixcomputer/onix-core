## Context

The `base` Home Manager profile is shared by every brittonr NixOS host
(`hm-laptop`, `hm-server`, `hm-desktop`). Its Nickel files are the source of
truth and thin Nix stubs consume them through `lib/wasm.nix`.

Live state observed on 2026-12-07:

- `tailscale status`: `aspen3` (`100.111.69.107`) and `aspen2`
  (`100.125.64.121`) are offline devices; the live ones are `aspen3-1`
  `100.108.13.4` and `aspen2-1` `100.82.25.30`. `tailscale-ssh-sync` writes
  `Host aspen3 …` → `100.111.69.107` because it keys aliases by device name.
- The Clan SSH CA line `@cert-authority ssh-ca,*.clan,*.local` is in every
  Clan host's system `known_hosts`; host certificates exist for `aspen1`,
  `aspen2`, `aspen3`, `bonsai` and `britton-desktop` (principal
  `<name>.clan`). `britton-mac-pro` has no certificate; the system
  `known_hosts` lists it by name and IP.
- ssh-clipboard 0.2.11 owns `~/.config/systemd/user/ssh-clipboard.service`
  and `~/.local/bin/ssh-clipboard`. `service install` canonicalizes its
  binary path; `update`'s reinstall uses `~/.local/bin/ssh-clipboard`
  verbatim. Peers run `$HOME/.local/bin/ssh-clipboard bridge`. The tool's
  own probe reads the `ssh-clipboard.service.d` drop-in directory.
- `rex` 1.0.1 offers no terminal attach (sessions are viewed in Rex.app);
  `herdr --remote <ssh-target> [--session NAME]` attaches over SSH and
  `herdr session list --json` reports sessions.

## Decisions

### Decision: One fleet table in Nickel

**Choice:** `fleet.ncl` lists the six daily-driver hosts with `tailscaleIp`
(contract: 100.64.0.0/10), `hostKeyAlias`, and `sessionUser`, plus the
doctor thresholds. `ssh.ncl` imports it for routes; `fleet-cli.nix` bakes it
into the scripts; `shell-functions.ncl` builds Fish completions from it.

**Rationale:** The inventory has no Tailscale addresses and is outside this
change; one table keeps SSH routing, `fx` and `onix-doctor` consistent.

### Decision: Tailscale route plus route-independent host key

**Choice:** Fleet hosts get `HostName <tailscaleIp>` and `HostKeyAlias`
(`<name>.clan` for certified hosts, `britton-mac-pro`, `britton-air.local`).
Existing `User` overrides (aspen3 → root, britton-desktop/britton-air →
brittonr) stay.

**Rationale:** ssh_config keeps the first value, and these blocks precede the
`Include ~/.ssh/tailscale_hosts`, so stale aliases lose. The Tailscale IP
works on the LAN (direct path) and when roaming. The alias makes the host
key verify the same way on every route; `aspen3.clan` is the alias the
profile already used. `britton-air.local` keeps the existing user
`known_hosts` entry valid. `_ssh-host-key-checks.nix` only pins the
desktop's deploy target and backup address, which this does not touch.

### Decision: Multiplex and keep alive everywhere

**Choice:** `Host *` gains `ServerAliveInterval 30`, `ServerAliveCountMax 3`,
`ControlMaster auto`, `ControlPersist 10m`, `ControlPath ~/.ssh/control/%C`;
`ssh.nix` creates `~/.ssh/control` with mode 0700 at activation.

**Rationale:** A dead path is detected in about 90 s, and repeat
connections (`fx`, `herdr --remote`, `scp`, `git`) reuse the master. `%C`
hashes the connection tuple so socket paths stay short.

### Decision: Fix ssh-clipboard with a drop-in, never the unit file

**Choice:** HM writes `ssh-clipboard.service.d/50-onix-session.conf`
(`ExecStart=` reset, `ExecStart=<ssh-clipboard-launch> daemon`,
`SuccessExitStatus=75`, `RestartPreventExitStatus=75`,
`PartOf=graphical-session.target`) and
`graphical-session.target.d/50-ssh-clipboard.conf` (`Wants=`). The launcher
exits 75 without `WAYLAND_DISPLAY`/`DISPLAY` in its environment, prefers an
executable `~/.local/bin/ssh-clipboard`, and otherwise execs this
generation's package. Activation seeds `~/.local/bin/ssh-clipboard` as a
link to `~/…/profile/bin/ssh-clipboard` (`home.profileDirectory`) only when
the path is missing or dangling, and after `reloadSystemd` clears
`reset-failed` and starts the unit when the user manager has a display.

**Rationale:** The unit and bridge stay tool-owned, so no HM-managed path is
contested. The launcher's store path is rooted by the current generation,
so ExecStart cannot go stale. Exit 75 handles headless hosts and the
pre-compositor `default.target` start without crash loops, while the
tool's `--headless-x11` mode (which sets `DISPLAY=:99` in the unit) still
starts. The profile link survives garbage collection and the updater
replaces it with a real file when it upgrades.

On macOS the LaunchAgent plist is also tool-owned; `onix-doctor` reports a
plist whose binary is gone and points at `ssh-clipboard update`, which
reinstalls the agent with the `~/.local/bin` path. Peer sync with aspen3
stays configured by `ssh-clipboard setup` (`ssh brittonr@100.108.13.4`).

### Decision: `fx` attaches Herdr sessions

**Choice:** `fleet-attach` (also `fx`): no arguments → fzf over every host's
`(ssh)` row plus sessions gathered in parallel (`ssh -o BatchMode=yes -o
ConnectTimeout=2 … herdr session list --json`, rows streamed as each host
answers); `fx HOST [SESSION]` → local `herdr [--session]` on the current
host, else `herdr --remote <user>@HOST [--session]`, else `ssh -t … herdr`;
`fx --ssh HOST`, `fx --list`. The remote command sets an explicit `PATH`
with `env` so it works under Fish and on Darwin.

**Rationale:** Herdr is the persistent terminal multiplexer on every fleet
host; Rex sessions cannot be attached from a terminal in 1.0.1.

### Decision: `onix-doctor` is a parallel shell check

**Choice:** One `writeShellApplication` (shellchecked) that runs the
Underclass probe and per-peer TCP probes of port 22 (1 s timeouts) in the
background while it checks `df` (`/`, `/nix`, `$HOME`, `~/git`, `~/.cache`,
`~/.cargo-target`, deduplicated by mount), `zpool list -Hp`, memory and swap
(`/proc/meminfo`; `sysctl`/`vm_stat` on Darwin), failed system and user
units (non-zero launchd agents on Darwin), and ssh-clipboard. `--json`
emits `{host, status, seconds, checks[]}`; exit 0/1/2 for ok/warn/fail.

### Decision: `od` is a Fish abbreviation

**Choice:** `owg` and `doc` are shell aliases; `od` is
`programs.fish.shellAbbrs.od = "onix-deploy"`.

**Rationale:** An alias would silently shadow coreutils `od(1)` in every
shell; the abbreviation expands visibly and `command od` still works.

## Risks / Trade-offs

- A persisted control master keeps the first connection's forwarded agent
  and options for 10 minutes; `ssh -O exit HOST` resets it.
- If Tailscale is down on either end, fleet aliases no longer fall back to
  mDNS/LAN; `ssh <lan-ip>` still works.
- The fleet table duplicates live Tailscale addresses; a re-registered
  device needs a one-line `fleet.ncl` update, which the SSH check pins.
