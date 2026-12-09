# Desktop UI Verification (`tests/desktop-ui`)

Atomic desktop UI audit suite verifying OP-XY hardware palette parity, top-bar
width/flush-corner budgets, Noctalia `rex-fleet` plugin linting, Rio terminal
configuration, 4K Braun micro-perforated grille wallpaper specification, live
multi-monitor `aspen3` Niri/Wayland compositor geometry, pure-JDK pixel-level
screenshot auditing (`DesktopVisualAudit.java`), live `noctalia` process/config/journal
health, and live-vs-repo deployment drift.

## Standalone Usage

```bash
# Default report mode (fails on declarative/geometry bugs; reports live drift & visual violations cleanly)
bash tests/desktop-ui/aspen3-ui-audit.sh

# Strict live gate (also exits non-zero on any live pixel violation, deployed drift, or fatal journal error)
ASPEN3_STRICT_LIVE=1 bash tests/desktop-ui/aspen3-ui-audit.sh
```

Environment overrides:
- `ASPEN3_UI_QA_OUT` — output directory for captured multi-monitor PNG screenshots (default: `${TMPDIR:-/tmp}/aspen3-ui-qa`).
- `ASPEN3_STRICT_LIVE` — set to `1` to fail when live pixel violations, deployed config drift, fatal `noctalia`/`niri` journal errors, or a stopped `noctalia` process are detected.
- `JAVA_HOME` — optional JDK home for `DesktopVisualAudit.java` (auto-discovered from `JAVA_HOME`, `PATH`, or `/nix/store/*-openjdk-*/bin`).
- `NIRI_SOCKET` — explicit Niri IPC socket (auto-detected from `${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/niri.*.sock` when unset).
- `WAYLAND_DISPLAY` — explicit Wayland display socket for `grim` capture (auto-detected from `${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/wayland-*` when unset).

## Pure-JDK Pixel Visual Auditor (`DesktopVisualAudit.java`)

Zero `python3` dependencies — uses standard JDK `javax.imageio.ImageIO`:

```bash
javac -d /tmp/audit-classes tests/desktop-ui/DesktopVisualAudit.java
java -cp /tmp/audit-classes DesktopVisualAudit [--strict] \
  <pngPath> <logicalWidth> <logicalHeight> <scale> <barThicknessLogical> <expectFlushTopBar>
```

Checks performed on real rendered pixels:
1. **Physical dimensions & non-blank entropy**: verifies PNG matches `logical * scale` (within fractional scaling rounding tolerance) and has real luminance variance and color diversity.
2. **Top-bar section collision detector**: estimates the top-bar background color from lower-luminance bar pixels, marks occupied horizontal columns, clusters widgets (`< 28 * scale` intra-widget bridge), and asserts a clean unoccupied gap `>= 18 * scale` px separating `center` from both `start` and `end` (catching `Nothing Playing` colliding into `rex-fleet` on narrow monitors like `eDP-1` 1462px logical).
3. **Flush-bar corner-ear detector**: when `expectFlushTopBar=true`, samples the `10 * scale × 10 * scale` upper-left and upper-right triangles directly beneath the bar against adjacent below-bar wallpaper pixels and flags dark corner overhangs (`> 35` luma drop with dark bar-colored tip, caused by `margin_edge = 0` paired with `radius > 0`).

## What `aspen3-ui-audit.sh` Verifies

**Part A — Declarative Config, Bar Budget & Theme Parity (headless & live):**
1. `noctalia plugins lint` on `inventory/home-profiles/brittonr/noctalia/plugins/rex-fleet` reports `0 errors, 0 warnings`.
2. `niri.nix` and `plugins/rex-fleet/widget.luau` include all 6 OP-1 encoder host hexes (`#FF4500`, `#7890A8`, `#2EBD6E`, `#E5A93C`, `#A8A8A4`, `#8E8E93`), with zero retired neon cyan (`#06b6d4`) or mud hexes (`#0b0b0d`, `#18181c`).
3. Bar budget & flush-bar rules: `bar.nix` sets `radius = 0` when not floating, trims `bar.main.end` to `<= 12` widgets (no `cpu`/`ram`/`disk`), caps `widget.media.max_length = 140` and `widget.active_window.max_length = 48`; `rex-fleet/widget.luau` caps `maxBarPills = 2`, strips raw `:port` suffixes from bar pills, and removes the 4 low-frequency bar icon buttons while preserving all IPC handlers and mouse actions.
4. `rio.nix` sets `#000000` background, `#F2F1ED` foreground, `#FF4500` cursor, `#242424` selection, `mode = "Plain"`, and all 16 OP-XY ANSI colors matching Pixel `GhosttyTerminalView`.
5. `inventory/home-profiles/shared/desktop/opxy-braun-wallpaper.nix` declares `3840`x`2160`, `#000000`, and `#161616` (plus on-disk `file` PNG validation when deployed).
6. `niri validate -c ~/.config/niri/config.kdl` exits `0`.

**Part B & C — Live Noctalia Health & Live-vs-Repo Drift:**
1. Detects live `noctalia` process via `pgrep` (handling Nix-wrapped `.noctalia-wrapp`), runs `noctalia config validate ~/.config/noctalia/config.toml`, and scans `journalctl --user --since '30 min ago'` for fatal `noctalia`/`niri` errors.
2. Audits live `~/.config/niri/config.kdl`, `~/.config/noctalia/config.toml`, live deployed `rex-fleet/widget.luau`, and `~/.config/rio/config.toml` against repo OP-XY and bar-budget rules, emitting `deployed_drift: [...]`.

**Part D & E — Exhaustive Multi-Monitor Niri + Pixel Audit:**
1. Validates all enabled Niri outputs and all windows across all workspaces for degenerate/NaN/zero sizes, tile overflow, and off-screen floating bounds.
2. Captures `grim` PNG screenshots of **every** enabled output (`HDMI-A-1`, `eDP-1`, etc.) and runs `DesktopVisualAudit` on each output, emitting `output_audits: [...]` and `visual_violations: [...]`.

On success, prints a single compact JSON object to `stdout` and exits `0`.

## Lattice Cross-Device DAG Integration

`aspen3-ui-audit.sh` runs as **Node 1 (`aspen3-desktop-ui`)** in the cross-device
verification DAG `OnixResearch/rex-android/workflows/cross-ui-verify.ncl` alongside
Pixel UI contract tests (Node 0) and cross-repo palette parity (Node 2):

```bash
ONIX_CORE_DIR="$HOME/git/onix-core" lattice run cross-ui-verify
```

## Flake Check

Hermetic compile-time and generated-config verification (including `bash -n` on
`aspen3-ui-audit.sh`, `javac` compilation of `DesktopVisualAudit.java`,
bar-budget & flush-radius assertions, `rex-fleet` pill/button assertions, and
all 16 OP-XY ANSI tones in generated `rio/config.toml` for `britton-desktop`
and `aspen3`):

```bash
nix build .#checks.x86_64-linux.desktop-opxy-generated --no-link
```
