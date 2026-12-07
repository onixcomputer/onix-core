# Tasks: britton-air twin HUD & liquid compute

- [x] Configure `services.sketchybar` + `hud/sketchybarrc.sh` + `hud/fleet-cockpit-macos.sh` + `hud/onix-hud-item.sh` in `machines/britton-air/hud-macos.nix`
- [x] Add `onix-jump-macos` (`choose-gui`/`fzf`) and `onix-flow-macos` (`Alt+Slash`, `Alt+Shift+F`) in `aerospace-keybinds.ncl` and `keymap-macos.nix`
- [x] Add battery-aware `onix-offload` liquid compute offload in `machines/britton-air/liquid-compute.nix`
- [x] Wire `./hud-macos.nix` and `./liquid-compute.nix` into `machines/britton-air/configuration.nix` and clean SC2016 in `deploy-britton-air.sh`
- [x] Pass `shellcheck -s bash`, Darwin `nix eval`, and Astra 6.2 audit
