## Why

aspen3 has a fleet cockpit: a Noctalia bar glyph that turns into a count when Kiln decisions, failed units or full disks need attention, an `onix-jump` palette on `Mod+Slash`, and (with the ephemeral decision deck) Decision Cards and a Flow Shield that mutes the bar during deep work. britton-air has none of it. Its macOS menu bar shows nothing about the fleet, AeroSpace has no palette or Flow Shield chord, and the laptop does not install `onix-doctor` because its Nix cannot evaluate `fleet-cli.nix` on its own.

The laptop also compiles, evaluates and runs agent swarms locally on battery, although britton-desktop (x86_64-linux) and britton-mac-pro (aarch64-linux, MLX) sit idle on the tailnet. Offloading that work by hand means typing the SSH alias, the remote path and the slice every time.

`deploy-britton-air.sh` still has one shellcheck finding (SC2016 on its `clan not found` message).

## What Changes

- Add `machines/britton-air/hud-macos.nix`, which turns on nix-darwin's `services.sketchybar` with a calm bar. It shows the focused AeroSpace workspace, an attention cockpit, the power source with the offload default (`⚡remote` on battery, `local` on AC) and a clock. The native menu bar auto-hides, and AeroSpace keeps a top gap the height of the bar.
- Add `fleet-cockpit-macos`, a bounded report that reads the shared Flow Shield state (`~/.local/state/onix-flow/state.json`), the pending Decision Cards (`~/.local/state/onix-deck/cards/*.json`), open Kiln decisions (`GET /v1/decisions`, 1 s cap) and a cached `onix-doctor --json` report. While Flow Shield is active the cockpit shows only a shield, with no count and no red.
- Add `onix-jump-macos`, a `choose` palette (`fzf` in a terminal) over AeroSpace windows, local and fleet Rex sessions, Herdr sessions (including Kiln's `kiln` sessions), `~/git` repositories, the Kiln cockpit and Decision Cards. `onix-deck-macos` is the same palette limited to cards and Kiln decisions.
- Add `onix-flow-macos` (`on [--minutes N] [--reason manual|focus]`, `off`, `toggle`, `status [--json]`). It writes the shared state file and triggers `onix_flow_change` in sketchybar. Turning it off prints and posts a three-line Return Brief.
- Bind `Alt+/` to `onix-jump-macos` and `Alt+Shift+F` to `onix-flow-macos toggle` in `aerospace-keybinds.ncl`, which mirrors aspen3's `Mod+Slash` and `Mod+Shift+F`.
- Install `onix-doctor`, `fleet-attach` and `fx` on britton-air by importing `fleet-cli.nix` with the evaluator's wasm plugins.
- Add `machines/britton-air/liquid-compute.nix` with `onix-offload` and the wrappers `offload`, `ocargo`, `onx` and `oomp`. On battery they run the command on britton-desktop (x86_64-linux) or britton-mac-pro (aarch64-linux or MLX) inside `agents.slice`, in the same `~/git` path, with streaming output and the remote exit status. On AC, or when the target is offline, they run the command locally.
- Quote `deploy-britton-air.sh`'s `nix develop` hint with double quotes so the script passes shellcheck.

## Impact

Only `machines/britton-air/` and this change package change. The Underclass tunnel, Rex, Herdr and the existing AeroSpace bindings stay as they are; the duplicate-chord and Herdr-prefix assertions cover the two new chords. Nothing changes on the remote hosts. Kiln currently authorises only britton-desktop, aspen3 and aspen1 as peers (`modules/kiln-fleet/lib.nix`), so until britton-air is added there the cockpit reports Kiln as `HTTP <code>` or unreachable and counts only cards and doctor warnings.
