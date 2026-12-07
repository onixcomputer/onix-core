# Cross-Device Continuity Specification Delta

## ADDED Requirements

### Requirement: Compositor startup stays lean

r[onix.brittonr.startup.lean] The `base` profile's compositor startup MUST
spawn only Noctalia, the clipboard history watcher, clipboard persistence,
and the polkit agent. It MUST NOT spawn `nm-applet`, `blueman-applet`, or
any user application.

#### Scenario: startup.ncl exports only session services

r[onix.brittonr.startup.lean.export]
- GIVEN `inventory/home-profiles/brittonr/base/startup.ncl`
- WHEN it is exported
- THEN `services` MUST name `noctalia`, `clipboard`, `clip-persist` and `polkit` only
- AND `apps` MUST be empty

### Requirement: Fleet SSH connections survive roaming and multiplex

r[onix.brittonr.ssh.continuity] Every SSH connection from the `base`
profile MUST use `ServerAliveInterval 30`, `ServerAliveCountMax 3`,
`ControlMaster auto`, `ControlPersist 10m`, and a `ControlPath` under
`~/.ssh/control/`, and activation MUST create that directory with mode 0700.

#### Scenario: Unmatched hosts inherit the defaults

r[onix.brittonr.ssh.continuity.defaults]
- GIVEN the rendered SSH config of the fixture Home Manager configuration
- WHEN `ssh -G` resolves a host with no block of its own
- THEN `serveraliveinterval` MUST be 30, `serveralivecountmax` 3,
  `controlmaster` auto and `controlpersist` 600
- AND `controlpath` MUST lie under `.ssh/control/`

### Requirement: Fleet hosts route over Tailscale with stable host keys

r[onix.brittonr.ssh.fleet_routes] Each host in `fleet.ncl` MUST resolve to
its Tailscale IPv4 address and its `HostKeyAlias` ahead of the generated
`~/.ssh/tailscale_hosts`. `aspen3` MUST keep `User root` and alias
`aspen3.clan`; `britton-desktop` MUST keep `User brittonr`.

#### Scenario: Fleet host resolution

r[onix.brittonr.ssh.fleet_routes.resolve]
- GIVEN the rendered SSH config and the exported `fleet.ncl`
- WHEN `ssh -G` resolves each fleet host name
- THEN `hostname` MUST equal that host's `tailscaleIp`
- AND `hostkeyalias` MUST equal its `hostKeyAlias`

#### Scenario: Invalid fleet address

r[onix.brittonr.ssh.fleet_routes.contract]
- GIVEN a fleet host whose `tailscaleIp` is outside 100.64.0.0/10
- WHEN `fleet.ncl` is exported
- THEN the export MUST fail

### Requirement: ssh-clipboard runs from a stable binary inside graphical sessions

r[onix.brittonr.ssh_clipboard.session] On Linux the `base` profile MUST
manage only a drop-in for the tool-owned `ssh-clipboard.service` that
replaces `ExecStart` with a generation-rooted launcher, MUST start the unit
with `graphical-session.target`, and MUST leave the unit inactive rather
than failed when no display is available. Home Manager MUST NOT manage
`~/.config/systemd/user/ssh-clipboard.service` or
`~/.local/bin/ssh-clipboard`.

#### Scenario: Headless host

r[onix.brittonr.ssh_clipboard.session.headless]
- GIVEN a user manager without `WAYLAND_DISPLAY` or `DISPLAY`
- WHEN `ssh-clipboard.service` starts
- THEN the launcher MUST exit 75
- AND systemd MUST NOT restart it or mark it failed

#### Scenario: Missing or dangling bridge

r[onix.brittonr.ssh_clipboard.session.bridge]
- GIVEN `~/.local/bin/ssh-clipboard` is absent or a dangling link
- WHEN Home Manager activates
- THEN the path MUST become a link to the per-user profile's `ssh-clipboard`
- AND an existing regular file MUST be left untouched

### Requirement: Fleet CLI

r[onix.brittonr.fleet_cli] The `base` profile MUST install `onix-doctor`,
`fleet-attach`, and `fx`, generated from `fleet.ncl`, and Fish MUST complete
their options and fleet host names.

#### Scenario: Health report

r[onix.brittonr.fleet_cli.doctor]
- GIVEN `onix-doctor --json`
- WHEN it runs on Linux or Darwin
- THEN it MUST print one JSON object with `host`, `status`, `seconds` and
  `checks`, each check carrying `group`, `name`, `status`
  (`ok|warn|fail|skip`) and `detail`
- AND it MUST cover disk, ZFS, memory, swap, failed units or agents,
  ssh-clipboard, the Underclass endpoint, and every other fleet peer
- AND it MUST exit 0, 1 or 2 for healthy, warnings or failures

#### Scenario: Attach

r[onix.brittonr.fleet_cli.attach]
- GIVEN `fx HOST [SESSION]`
- WHEN HOST is another fleet host and `herdr` is installed locally
- THEN it MUST exec `herdr --remote <sessionUser>@HOST` with
  `--session SESSION` unless SESSION is empty or `default`

### Requirement: Shell shortcuts follow the single-trunk workflow

r[onix.brittonr.shell.single_trunk] The `base` profile MUST NOT define
`nrs` or `cu`. It MUST alias `owg` to `onix-worktree-gc` and `doc` to
`onix-doctor`, and Fish MUST abbreviate `od` to `onix-deploy`. `cc` and
`copypath` MUST copy through `wl-copy` under Wayland, `pbcopy` on macOS,
and OSC 52 otherwise.
