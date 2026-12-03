# Rex fleet design

The immutable upstream Nix release provides the executable on each supported platform. The NixOS base tag covers both Clan and the OnixOS build of `aspen2`. Its `rex.service` in the systemd user manager is only eligible for `brittonr`, whose user manager lingers at boot. Rex keeps its normal per-user socket and state paths. SSH is the only remote transport; there is no Rex TCP listener. The server uses `xterm-256color` so sessions can SSH to machines without Rex terminfo without changing fleet SSH configuration.

On `britton-air`, a system LaunchDaemon runs the CLI server as the primary user, not root. Install [Rex for macOS](https://www.superlogical.com/rex/download) on the Mac (macOS 15+), then use **Add Remote Host…** with the same `ssh://` addresses as the CLI. The upstream Nix release does not include the app bundle.

## Operator commands

```sh
rex version
REX_AUTOSTART=0 rex ls
rex -S ssh://brittonr@aspen1.local ls
```

Use the user login and the existing SSH hostname or address of each target. On Linux, inspect the service with `systemctl --user status rex` and `journalctl --user -u rex`. On the Mac, inspect it with `sudo launchctl print system/org.nixos.rex`. Check the unit state before `rex ls` so an automatically launched server cannot mask a failed service. A Rex server restart ends running processes; restoring the session layout and scrollback is not process continuation.
