## Implementation

- [x] [serial] Point the Underclass tunnel and OMP provider at `100.110.43.11` with a shared non-multiplexed option list, a connect timeout and a launchd throttle. r[onix.britton-air.underclass-tailnet]
- [x] [serial] Route the `britton-desktop`, `aspen3`, `aspen1` and `britton-mac-pro` SSH aliases over the tailnet with keepalive and multiplexing settings, and pin their Clan-vars host keys in `programs.ssh.knownHosts`. r[onix.britton-air.tailnet-ssh]
- [x] [serial] Remove `nix.linux-builder`, `power.sleep.computer = "never"` and `disablesleep 1`. Set pmset AC and battery sleep timers and clean up `/var/lib/linux-builder`. r[onix.britton-air.laptop-power]
- [x] [serial] Remove the duplicate `modules/swarm-news/client.nix` import.
- [x] [serial] Add `aerospace-keybinds.ncl` and `keymap-macos.nix` to project `keymap.ncl` onto `services.aerospace`, with chord-uniqueness and Herdr-prefix assertions. r[onix.britton-air.aerospace-keymap]
- [x] [serial] Add `deploy-britton-air.sh`, which runs the AGENTS.md remote-evaluation deploy under a Kiln hold with rollback on activation failure. r[onix.britton-air.deploy-script]

## Verification

- [x] [serial] Evaluate `darwinConfigurations.britton-air.config.system.build.toplevel.drvPath`, then inspect the tunnel, `nix.linux-builder.enable`, the SSH config, known hosts, activation script and AeroSpace bindings. r[onix.britton-air.underclass-tailnet] r[onix.britton-air.tailnet-ssh] r[onix.britton-air.laptop-power] r[onix.britton-air.aerospace-keymap]
- [x] [serial] Run `shellcheck` and `deploy-britton-air.sh --dry-run`. Probe the remote tool paths read-only over Tailscale. r[onix.britton-air.deploy-script]
- [ ] [serial] Deploy with `deploy-britton-air.sh` from `main`. Grant AeroSpace the Accessibility permission, then confirm `pmset -g` shows lid sleep re-enabled, the tunnel serves `127.0.0.1:8080` off-LAN and `/var/lib/linux-builder` is gone. r[onix.britton-air.deploy-script] r[onix.britton-air.laptop-power] r[onix.britton-air.underclass-tailnet]
