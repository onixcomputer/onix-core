# Desktop UI Verification (`tests/desktop-ui`)

Atomic desktop UI audit suite verifying OP-XY hardware palette parity, Noctalia
`rex-fleet` plugin linting, Rio terminal configuration, 4K Braun micro-perforated
grille wallpaper specification, and live `aspen3` Niri/Wayland compositor geometry.

## Standalone Usage

```bash
bash tests/desktop-ui/aspen3-ui-audit.sh
```

Environment overrides:
- `ASPEN3_UI_QA_OUT` — output directory for captured PNG screenshots (default: `${TMPDIR:-/tmp}/aspen3-ui-qa`).
- `NIRI_SOCKET` — explicit Niri IPC socket (auto-detected from `${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/niri.*.sock` when unset).
- `WAYLAND_DISPLAY` — explicit Wayland display socket for `grim` capture (auto-detected from `${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/wayland-*` when unset).

### What It Verifies

**Part A — Declarative Config & Theme Parity (headless & live):**
1. `noctalia plugins lint` on `inventory/home-profiles/brittonr/noctalia/plugins/rex-fleet` reports `0 errors, 0 warnings` (when `noctalia` is in `PATH`).
2. `niri.nix` and `plugins/rex-fleet/widget.luau` include all 6 OP-1 encoder host hexes (`#FF4500`, `#7890A8`, `#2EBD6E`, `#E5A93C`, `#A8A8A4`, `#8E8E93`), and `niri.nix`, `rio.nix`, and `widget.luau` contain zero retired neon cyan (`#06b6d4`) or mud hexes (`#0b0b0d`, `#18181c`).
3. `rio.nix` sets `#000000` background, `#F2F1ED` foreground, `#FF4500` cursor, `#242424` selection, `mode = "Plain"`, and all 16 OP-XY ANSI colors matching Pixel `GhosttyTerminalView`.
4. `inventory/home-profiles/shared/desktop/opxy-braun-wallpaper.nix` declares `3840`x`2160`, `#000000`, and `#161616`; if `~/.local/share/wallpapers/opxy-braun-grille.png` is deployed on disk, verifies via `file` that it is a valid `3840 x 2160` PNG.
5. `niri validate -c ~/.config/niri/config.kdl` exits `0` (when `niri` is in `PATH` and the live config file exists).

**Part B — Live `aspen3` Niri + Wayland Compositor Audit (auto-detected):**
1. Queries `niri msg -j outputs`, `workspaces`, and `windows` via `jq`, asserting `output_count >= 1`, positive logical dimensions and scale on every enabled output, zero degenerate windows (`window_size` and `tile_size` strictly positive), and zero layout anomalies (orphaned workspaces, tile overflow, oversized tiles, or completely off-screen floating windows).
2. Records `systemctl --user is-active` liveness for `rex.service`, `noctalia.service`, and `rex-niri-daemon.service` without failing in headless environments.
3. Captures the primary output non-intrusively via `grim -o <output> "$OUT_DIR/aspen3-screen.png"` when Wayland is live and verifies the PNG header and exact physical dimensions match Niri's active output mode (accounting for output transform).

On success, prints a single compact JSON object to `stdout` and exits `0`. Any violation prints a diagnostic to `stderr` and exits non-zero.

## Lattice Cross-Device DAG Integration

`aspen3-ui-audit.sh` runs as **Node 1 (`aspen3-desktop-ui`)** in the cross-device
verification DAG `OnixResearch/rex-android/workflows/cross-ui-verify.ncl` alongside
Pixel UI contract tests (Node 0) and cross-repo palette parity (Node 2):

```bash
ONIX_CORE_DIR="$HOME/git/onix-core" lattice run cross-ui-verify
```

## Flake Check

Hermetic syntax and generated-config verification (including `bash -n` on
`aspen3-ui-audit.sh` and all 16 OP-XY ANSI tones in generated `rio/config.toml`
for both `britton-desktop` and `aspen3`):

```bash
nix build .#checks.x86_64-linux.desktop-opxy-generated --no-link
```
