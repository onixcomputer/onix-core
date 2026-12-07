## Design

### Tailnet-first SSH

`configuration.nix` defines one `tailnet` map (`britton-desktop` `100.110.43.11`, `aspen3` `100.108.13.4`, `aspen1` `100.100.103.95`, `britton-mac-pro` `100.106.23.67`). The Underclass LaunchAgent and the OMP provider's `apiKey` command use the same `desktopSshOptions` list: `BatchMode`, `StrictHostKeyChecking=yes`, `ConnectTimeout=10`, `ControlMaster=no`, `ControlPath=none`, `HostName=100.110.43.11` and `HostKeyAlias=britton-desktop.local`. They still run `/usr/bin/ssh`, because macOS's local-network policy blocks the store OpenSSH from a LaunchAgent.

The interactive aliases use `ControlMaster auto` with `ControlPersist 10m`. A persisting master forks into the background, which launchd would treat as an exit and restart in a loop, so both non-interactive callers bypass multiplexing. `ThrottleInterval = 30` limits retries while the tailnet is unreachable.

nix-darwin's `programs.ssh.knownHosts` writes each host's Clan-vars public key (`lib/ssh-host-keys.nix`) to `/etc/ssh/ssh_known_hosts`, under its bare name, its alias (`britton-desktop.local`, `aspen3.clan`, `aspen1.local`) and its tailnet address. Strict host-key checking therefore works off-LAN without trust-on-first-use. The `britton-desktop.local` alias also keeps any existing user `known_hosts` entry valid.

`britton-mac-pro` accepts the operator key only for `root` (restricted, so it gets no PTY), so its alias logs in as `root`. The other three log in as `brittonr`.

### Laptop power and the retired builder

`nix.linux-builder` is removed. `_builder-checks.nix` reads only NixOS configurations and rejects any `192.168.1.60` route, and `_machine-checks.nix` builds Darwin toplevels only on Darwin, so no check depends on the VM. Sleep is managed only through `pmset` in `postActivation`: AC `sleep 30`/`displaysleep 10`, battery `sleep 15`/`displaysleep 5`, and `disablesleep 0` to undo the persistent `disablesleep 1` that the old generation set. nix-darwin's `power.sleep` is no longer set, because its `systemsetup` calls cannot set separate AC and battery values. The same script deletes `/var/lib/linux-builder` once `org.nixos.linux-builder.plist` is gone. The VM was `ephemeral`, so the image held no state.

### Keymap projection

`paneru` is not in the pinned nixpkgs. `aerospace` 0.21.3 is, and nix-darwin has `services.aerospace`. `aerospace-keybinds.ncl` imports `keymap.ncl`, `apps.ncl` and `settings.ncl` and writes the bindings in Niri notation (`Mod+Control+h`). It then translates them to AeroSpace notation (`alt-ctrl-h`) and validates every key name and every command verb.

`Mod` maps to Option because, on a Mac keyboard, Option sits where Super sits on a PC keyboard, and Cmd chords stay with macOS applications. Herdr's prefix (`modifiers.secondary` + `herdr.prefixKey`, `alt-space`) also lands on Option, so the Nix stub asserts that no binding takes it and that no two bindings share a chord.

The projection covers:

- focus and move (hjkl and arrows);
- monitor focus and move;
- workspaces 1–10;
- `join-with` for Niri's consume/expel;
- resize, with the 10 % step converted to 144 px against a 1440 px reference width;
- close, fullscreen, accordion toggle and reload;
- launching the terminal (kitty, from the package set), the browser and btop.

LibreWolf is not cached for Darwin, so the browser binding opens an installed LibreWolf and falls back to Safari. The x86_64-linux wasm plugins evaluate the Nickel, as in `niri-keybinds.nix`, because the laptop is always evaluated on britton-desktop.

### Deploy helper

`deploy-britton-air.sh` follows the AGENTS.md procedure. Under `kiln-fleet hold --scope 'britton-air system'` (30 minute lease, renewed and released by `hold`), it:

1. evaluates `drvPath`, `outPath`, the deployed secret generators and the sops upload directory in a single evaluation;
2. runs `nix copy --derivation` to `ssh-ng://root@100.70.100.40?remote-program=/run/current-system/sw/bin/nix-daemon`;
3. runs `nix-store --realise` on the laptop and checks that the result is the evaluated `outPath`;
4. uploads secret vars when there are any;
5. records the current system profile target, runs `nix-env --set`, then `<system>/activate`.

If activation fails, it restores and re-activates the previous system. The script also prints the rollback command.

`clan vars upload` can dial only the inventory deploy target (`192.168.1.60`). When generators exist, the script therefore populates the vars locally with `--directory` and installs them the way Clan does: root-owned, directories 0700, files 0400, replacing the previous upload. britton-air currently declares no generators, so the step is skipped. `--target` selects another address, `--dry-run` evaluates only, and `--no-claim` is for runs while Kiln is down.

The laptop keeps nixpkgs' Nix 2.34. `inputs.nix` builds for aarch64-darwin, but `shared-nix.nix` deliberately keeps `wasm-builtin` on NixOS only. Making the laptop evaluate the flake itself would mean building and trusting the Nix fork on Darwin, which is out of scope here.

## Verification

1. `nix eval --raw .#darwinConfigurations.britton-air.config.system.build.toplevel.drvPath` succeeds.
2. `nix eval` confirms the tunnel arguments, `nix.linux-builder.enable = false`, the rendered `~/.ssh/config`, `/etc/ssh/ssh_known_hosts`, the pmset activation lines and the AeroSpace binding table.
3. `shellcheck` and `deploy-britton-air.sh --dry-run` pass. A read-only SSH probe of `root@100.70.100.40` confirms the remote `nix-daemon`, `nix-store` and `nix-env` paths that the script uses.
