# Spec: air-twin-hud-liquid-compute

## ADDED Requirements

### Requirement: britton-air provides a calm SketchyBar twin of aspen3's Fleet Cockpit
`machines/britton-air/hud-macos.nix` SHALL enable `services.sketchybar` with a bounded probe honoring `~/.local/state/onix-flow/state.json`, counting pending Decision Cards and Kiln decisions, and providing `onix-jump-macos` (`Alt+Slash`) and `onix-flow-macos` (`Alt+Shift+F`) without conflicting with Herdr's prefix.

### Requirement: britton-air supports battery-aware liquid compute offload
`machines/britton-air/liquid-compute.nix` SHALL provide `onix-offload` routing heavy builds/swarms to headless `britton-desktop` or `britton-mac-pro` when on battery (or forced via `--remote`), preserving exit codes and falling back cleanly when offline.
