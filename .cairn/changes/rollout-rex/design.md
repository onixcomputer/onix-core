# Rex fleet design

The immutable upstream Nix release provides the executable on each supported platform. The NixOS base tag covers both Clan and the OnixOS build of `aspen2`. Its `rex.service` in the systemd user manager is only eligible for `brittonr`, whose user manager lingers at boot. Rex keeps its normal per-user socket and state paths. SSH is the only remote transport; there is no Rex TCP listener. The server uses `xterm-256color` so sessions can SSH to machines without Rex terminfo without changing fleet SSH configuration.

On `britton-air`, a system LaunchDaemon runs the CLI server as the primary user, not root. Install [Rex for macOS](https://www.superlogical.com/rex/download) on the Mac (macOS 15+), then use **Add Remote Host…** with the same `ssh://` addresses as the CLI. The upstream Nix release does not include the app bundle.

The live `aspen2` runs OnixOS's systemd-host build rather than the NixOS output. Its operator account uses the same pinned upstream release in `~/.local/bin/rex`, with upstream's user `rex.service` and `rex.socket`. The existing linger setting and a `default.target` dependency start Rex at boot. No OS generation was changed. This user installation needs to be removed if that host is migrated back to the NixOS-managed service.

`britton-mac-pro` does not have a personal operator account and keeps its existing root-only SSH policy. The prepared configuration uses the upstream shared server as a locked `rex` system user with an owner-only socket. Once deployed, connect using `rex -S ssh://root@100.106.23.67/run/rex/server.sock ls`; terminals on that server run as `rex`, not root.

## Operator commands

```sh
rex version
REX_AUTOSTART=0 rex ls
rex -S ssh://brittonr@aspen1.local ls
```

Use the user login and the existing SSH hostname or address of each target. On Linux, inspect the service with `systemctl --user status rex` and `journalctl --user -u rex`. On the Mac, inspect it with `sudo launchctl print system/org.nixos.rex`. Check the unit state before `rex ls` so an automatically launched server cannot mask a failed service. A Rex server restart ends running processes; restoring the session layout and scrollback is not process continuation.

## Rollout evidence

- Rex 1.0.1 answered an SSH session query on `britton-desktop`, `aspen1`, `aspen2`, `aspen3`, `molten-vm-bd1`, `molten-vm-a1-1`, and `molten-vm-a3-1`. The `molten-vm-bd1` canary ran `id -un` as `brittonr`; a fresh Rex SSH connection could still read the session, which was then removed. User lingering was enabled on all seven. No reboot was performed.
- The NixOS switches used the clean `8cd5f373` main snapshot. The desktop, aspen1, and aspen3 switches returned exit 4 for existing unrelated units; the new generations remained active, Rex was verified separately, and the deployer's Kiln pauses were cleared. The desktop Kiln factory smoke check passed.
- The Mac Pro server and the Spark kernel interface fix are uncommitted and unapplied. The Mac Pro unit evaluated as `rex` with mode `0600` and no firewall opening. The Spark fix evaluated all three toplevels without changing the Canonical kernel; closure realization and live application were not verified.
- The MacBook Air was unreachable over LAN and the tailnet. Its launchd configuration evaluated; neither it nor the native app was installed. The Framework, Bonsai, Pine, UTM VM, three `chv-dev` VMs, and `molten-vm-bd2` and `molten-vm-a1-2` were also unreachable from the deploy host.
