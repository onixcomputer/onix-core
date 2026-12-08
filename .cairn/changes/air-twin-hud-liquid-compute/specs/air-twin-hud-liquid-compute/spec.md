# Spec: air-twin-hud-liquid-compute

## ADDED Requirements

### Requirement: britton-air provides a calm SketchyBar twin of aspen3's Fleet Cockpit

r[onix.air-hud.sketchybar_cockpit] `machines/britton-air/hud-macos.nix` SHALL enable `services.sketchybar` with a bounded probe honoring `~/.local/state/onix-flow/state.json`, counting pending Decision Cards and Kiln decisions, and providing `onix-jump-macos` (`Alt+Slash`) and `onix-flow-macos` (`Alt+Shift+F`) without conflicting with Herdr's prefix.

#### Scenario: Flow Shield mutes non-critical cockpit counts while preserving critical alerts

- GIVEN `services.sketchybar` is enabled on `britton-air` and Flow Shield is active in `~/.local/state/onix-flow/state.json`
- WHEN `fleet-cockpit-macos` probes pending Decision Cards, Kiln decisions, and cached `onix-doctor` state
- THEN the cockpit MUST render the muted shield state when zero critical cards or failed doctor checks exist
- AND `onix-jump-macos` (`Alt+Slash`) and `onix-flow-macos` (`Alt+Shift+F`) MUST remain bound without colliding with Herdr's prefix

### Requirement: britton-air supports battery-aware liquid compute offload

r[onix.air-hud.liquid_compute_offload] `machines/britton-air/liquid-compute.nix` SHALL provide `onix-offload` routing heavy builds/swarms to headless `britton-desktop` or `britton-mac-pro` when on battery (or forced via `--remote`), preserving exit codes and falling back cleanly when offline.

#### Scenario: Battery-powered build routes remotely and falls back when unreachable

- GIVEN `britton-air` is running on battery power and the operator invokes `onix-offload` for a build or agent command
- WHEN `britton-desktop` (or `britton-mac-pro` for `aarch64-linux` / MLX workloads) is reachable over Tailscale SSH
- THEN `onix-offload` MUST execute the command remotely inside `agents.slice` and propagate its exact exit status
- AND WHEN the target host is unreachable in `--auto` mode, `onix-offload` MUST fall back to local execution cleanly
