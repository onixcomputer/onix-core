## Phase 1: Startup and shell

- [x] [serial] Remove `nm-applet`, `blueman-applet` and every app spawn from `startup.ncl`, and the placeholders only they used from `startup.nix`. r[onix.brittonr.startup.lean] r[onix.brittonr.startup.lean.export]
- [x] [serial] Replace `nrs`/`cu` with `owg`, `doc` and the Fish `od` abbreviation; route `cc`/`copypath` through `_clip_copy`. r[onix.brittonr.shell.single_trunk]

## Phase 2: SSH continuity

- [x] [serial] Add `fleet.ncl` with the six daily-driver hosts, their Tailscale IPv4 contract, host-key aliases, session users and doctor thresholds. r[onix.brittonr.ssh.fleet_routes.contract]
- [x] [serial] Add keepalive and multiplexing defaults to `ssh.ncl`/`ssh.nix`, create `~/.ssh/control` at activation, and route fleet hosts over Tailscale with `HostKeyAlias`. r[onix.brittonr.ssh.continuity] r[onix.brittonr.ssh.fleet_routes]
- [x] [serial] Extend `brittonr-nickel-home-ssh` to assert the defaults and every fleet host's route and alias. r[onix.brittonr.ssh.continuity.defaults] r[onix.brittonr.ssh.fleet_routes.resolve]

## Phase 3: ssh-clipboard

- [x] [serial] Add the service drop-in, graphical-session hook, exit-75 launcher, bridge seeding and post-switch restart to `ssh-clipboard.nix`. r[onix.brittonr.ssh_clipboard.session] r[onix.brittonr.ssh_clipboard.session.headless] r[onix.brittonr.ssh_clipboard.session.bridge]

## Phase 4: Fleet CLI

- [x] [serial] Add `fleet-cli.nix` with `onix-doctor` and `fleet-attach`/`fx`, and Fish completions in `shell-functions.ncl`. r[onix.brittonr.fleet_cli] r[onix.brittonr.fleet_cli.doctor] r[onix.brittonr.fleet_cli.attach]

## Phase 5: Verification

- [x] [serial] Export every changed Nickel file; confirm an out-of-range `tailscaleIp` fails the contract. r[onix.brittonr.ssh.fleet_routes.contract]
- [x] [serial] Evaluate the `aspen3` and `britton-desktop` NixOS toplevels and the `britton-air` Darwin toplevel. r[onix.brittonr.fleet_cli]
- [x] [serial] Build `brittonr-nickel-home-ssh`, `brittonr-nickel-home-mime` and the Home Manager checks. r[onix.brittonr.ssh.continuity.defaults] r[onix.brittonr.ssh.fleet_routes.resolve]
- [x] [serial] Build the fleet CLI and launcher; run `onix-doctor`, `onix-doctor --json`, `fx --list`, and the launcher without a display on britton-desktop. r[onix.brittonr.fleet_cli.doctor] r[onix.brittonr.fleet_cli.attach] r[onix.brittonr.ssh_clipboard.session.headless]

## Phase 6: Rollout (not in this change)

- [ ] [serial] Deploy through `onix-deploy` from `main` after merge; then on aspen3 confirm `systemctl --user is-active ssh-clipboard` and `onix-doctor`. r[onix.brittonr.ssh_clipboard.session]
- [ ] [serial] Wire `base` (or `fleet-cli.nix`) into britton-air's Home Manager user so the fleet CLI and SSH defaults reach macOS. r[onix.brittonr.fleet_cli]
