# Tasks: britton-air twin HUD & liquid compute

- [x] [parallel] Configure `services.sketchybar` + `hud/sketchybarrc.sh` + `hud/fleet-cockpit-macos.sh` + `hud/onix-hud-item.sh` in `machines/britton-air/hud-macos.nix` r[onix.air-hud.sketchybar_cockpit]
- [x] [parallel] Add `onix-jump-macos` (`choose-gui`/`fzf`) and `onix-flow-macos` (`Alt+Slash`, `Alt+Shift+F`) in `aerospace-keybinds.ncl` and `keymap-macos.nix` r[onix.air-hud.sketchybar_cockpit]
- [x] [parallel] Add battery-aware `onix-offload` liquid compute offload in `machines/britton-air/liquid-compute.nix` r[onix.air-hud.liquid_compute_offload]
- [x] [serial] Wire `./hud-macos.nix` and `./liquid-compute.nix` into `machines/britton-air/configuration.nix` and clean SC2016 in `deploy-britton-air.sh` r[onix.air-hud.sketchybar_cockpit] r[onix.air-hud.liquid_compute_offload]
- [x] [serial] Pass `shellcheck -s bash`, Darwin `nix eval`, and Astra 6.2 audit r[onix.air-hud.sketchybar_cockpit] r[onix.air-hud.liquid_compute_offload]
