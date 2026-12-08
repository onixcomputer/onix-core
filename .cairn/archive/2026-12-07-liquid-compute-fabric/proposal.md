## Why

`brittonr` moves continuously across three daily-driver surfaces—`aspen3` (Linux / Niri + Noctalia), `britton-air` (macOS / OmniWM v0.9.0), and mobile Rex clients over Tailscale—while heavy agent, build, and accelerator workloads run across `britton-desktop` (x86_64 + P150s), `aspen1` / `aspen2` (ROCm GPU), `cproof-brittonr`, and `britton-mac-pro` (aarch64 + MLX).

The baseline `rex-niri` bridge solved single-host session attachment, focus-to-ownership sync (`SIGUSR1`/`SIGUSR2`), clickable alerts, and basic port forwarding, but left four operational seams:

1. **Manual port forwarding and missing two-way file flow**: Remote dev servers required per-port `rex-niri forward` invocations instead of stable local `.localhost` addresses, and file transfer only worked downstream (`download_begin`) with no CLI `upload_begin` path.
2. **Host-pinned sessions and fragile reboots**: Moving an active workspace from a laptop to a workstation meant manually recreating directories and panes, and a host reboot lost the session layout and OSC 7577 program resume state.
3. **Linux-only desktop integration**: `pkgs/rex-niri/default.nix` and `src/niri.rs` only targeted Niri on Linux (`lib.platforms.linux`), leaving `britton-air` (OmniWM) without `rex-niri`, `Follow-Me Desk` continuity, or Mobile-to-Desktop parity.
4. **Unassisted routing and triage**: Choosing where to offload work (`place`) ignored battery/AC state and Kiln capability metadata, and `next-attention` did not pair blocked Rex agents with pending `onix-deck` Decision Cards or styled web preview tiles.

## What Changes

Introduce the **Liquid Compute Fabric** across `pkgs/rex-niri/`, `inventory/home-profiles/brittonr/noctalia/` (`aspen3`), and `machines/britton-air/` (`britton-air`) in three coordinated phases on top of a cross-OS foundation:

- **Cross-OS Foundation (`pkgs/rex-niri/default.nix`, `src/wm.rs`)**:
  - Broaden `rex-niri` to `lib.platforms.unix`, wrapping Linux-only tools (`fuzzel`, `libnotify`, `wl-clipboard`, `xdg-utils`) only on Linux while keeping `openssh` on both Linux and Darwin.
  - Add `src/wm.rs` auto-detecting `Niri` (`NIRI_SOCKET` / `niri.wayland-*.sock`), `OmniWm` (`omniwmctl`), or `None`, unifying window listing/focus, desktop open (`xdg-open` / `open`), clipboard (`wl-copy` / `pbcopy`), and notifications (`notify-send` / `osascript`).
- **Phase A — Port Mesh, Live Pour, OSC 7577 Resurrection, Two-Way Upload**:
  - **Zero-Click Local HTTP Port Mesh (`src/port_mesh.rs`)**: Loopback (`127.0.0.1:<port>`, default `18080`, `REX_NIRI_PORT_MESH_PORT`) HTTP/1.1 + WebSocket upgrade reverse proxy with `/` + `/api/ports` dashboard, `<port>.<host-slug>.localhost` and `<session-slug>.<host-slug>.localhost` routing, lazy cached SSH tunnels (10-minute idle reap), and `PortInfo.mesh_url`.
  - **Live Pour-to-Host (`rex-niri pour`)**: Moves or clones a live (or focused) Rex session's CWD (`terminal::Pwd`), multi-pane split layout (`session::View`), and safe OSC 7577 resume metadata (`terminal::ProgramResumeRecords`) onto an explicit, picked, or placed target host.
  - **OSC 7577 Snapshot & Reboot Resurrection (`src/snapshot.rs`, `rex-niri snapshot`, `rex-niri resurrect`)**: Periodic (60s) and event-driven atomic `0600` per-host snapshots under `~/.local/state/rex-niri/snapshots/<host>.json` plus diff-based recreation on `resurrect`.
  - **Two-Way Upload (`rex-niri upload`)**: Client-to-server file streaming via `com.superlogical.terminal.upload_begin` and `rex.data.bytes.v1` (100 MiB cap), defaulting to the focused `rex.*` window.
- **Phase B — Cross-OS WM Parity, Follow-Me Desk, Mobile Tailscale Pairing**:
  - **Follow-Me Desk (`src/desk.rs`, `rex-niri desk save|restore|status`)**: Saves open `rex.*` tile order, focus, and active Port Mesh URLs to `~/.local/state/rex-niri/desk.json` (`0600`) and restores live tiles across Linux (`aspen3`) and macOS (`britton-air`).
  - **Mobile Tailscale Pairing & Compositor Wiring**:
    - `aspen3` (`inventory/home-profiles/brittonr/noctalia/`): `REX_NIRI_PORT_MESH_PORT=18080`, `^rex\.preview\.` cyan rule (`#06b6d4`), conflict-free Niri chords (`Mod+Control+Return`, `Mod+R`, `Mod+Shift+A`, `Mod+Control+P`, `Mod+Control+D`), Noctalia `session_locked` running `rex-niri desk save` before `rex-niri disown-all` (yielding resize ownership to Mobile Rex over Tailscale), and `widget.luau` Port Mesh row.
    - `britton-air` (`machines/britton-air/`): `hud-macos.nix` (`rexNiri` package, `REX_NIRI_PORT_MESH_PORT`, `REX_NIRI_ALLOW_REMOTE_OPEN`, launchd agents `rex-fleet-tunnels` and `rex-niri-daemon`), `onix-jump-macos.sh` preferring `rex-niri status --json --timeout-ms 900` / `rex-niri open`, and collision-free OmniWM chords (`Option+Control+Return`, `Option+Shift+R`, `Option+Shift+A`, `Option+Control+D`, `Option+Control+P`).
- **Phase C — Intent Placement, Attention Autopilot, Web Preview Tiles**:
  - **Battery- and Kiln-Aware `place` (`src/placement.rs`, `rex-niri place`)**: Combines reachable Rex hosts, local power state (`AC` vs battery), hardware capability mapping (`p150`, `rocm`/`gpu`, `macos`/`mlx`, `fast-build`/`ram`, `local`, `auto`), and bounded (400ms) `$KILN_FLEET_SERVER/v1/placement/capabilities` queries.
  - **Attention Autopilot (`rex-niri next-attention --pair`)**: Focuses the highest-priority `blocked`/`error` session and spawns `onix-deck --spawn` alongside it when `onix-deck --count` is non-zero.
  - **Web Preview Tiles (`rex-niri preview <HOST> <PORT>`)**: Launches Port Mesh (or `forward` fallback) previews styled under `^rex\.preview\.` in Niri.

## Impact

- **Code & Config Scope**:
  - `pkgs/rex-niri/` (`Cargo.toml`, `default.nix`, `src/{wm,port_mesh,snapshot,desk,placement,daemon,endpoint,niri,pids,status,tunnels,validate,wire}.rs`, `src/bin/{rex_niri,rex_attach}.rs`, `tests/live_smoke.rs`)
  - `inventory/home-profiles/brittonr/noctalia/` (`rex-niri.nix`, `niri.nix`, `lib/niri-keybinds.ncl`, `noctalia-sections/extras.nix`, `plugins/rex-fleet/widget.luau`)
  - `machines/britton-air/` (`hud-macos.nix`, `hud/onix-jump-macos.sh`, `omniwm-keybinds.ncl`, `keymap-macos.nix`)
  - This change package (`.cairn/archive/2026-12-07-liquid-compute-fabric/`)
- **Security Posture**: Enforces strict loopback binding and `fleet_cache`-allowlisted `Host:` routing on Port Mesh (no open SSRF), strips `env` maps from OSC 7577 snapshots and default pours, enforces case-insensitive raw + post-sanitization executable extension blocking on `file://` downloads, and trust-gates remote `client.url.open` and `client.niri.focus` (with `--existing-only` existence validation).
- **Operational Risks**: On-demand Port Mesh SSH tunnels depend on tailnet/SSH reachability (`BatchMode=yes`); remote pours and resurrections create new Rex sessions on target hosts rather than migrating kernel PTY file descriptors live; `britton-air` evaluation on Linux requires cross-system Nix package compatibility (`lib.platforms.unix`).

## Affected Specs

- `liquid-compute-fabric`: new specification defining the cross-OS `rex-niri` WM abstraction, Phase A (Port Mesh, Pour, OSC 7577 Snapshot/Resurrect, Upload), Phase B (Follow-Me Desk, `aspen3` Niri/Noctalia + `britton-air` OmniWM + Mobile Tailscale pairing), Phase C (`place`, `next-attention --pair`, `preview`), and security invariants.
