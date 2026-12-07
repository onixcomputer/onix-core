## Context

The Liquid Compute Fabric builds directly on the verified `rex-niri` foundation in `pkgs/rex-niri/`, Noctalia/Niri integration in `inventory/home-profiles/brittonr/noctalia/`, and the existing `britton-air` HUD/OmniWM stack in `machines/britton-air/`:

- `rex-niri` connects to local and SSH-tunnelled `rex` servers (`$XDG_RUNTIME_DIR/rex/server.sock` and `$XDG_RUNTIME_DIR/rex-fleet/<host>.sock`) using `rex.control.v1`, `rex.data.terminal.v1`, and `rex.data.bytes.v1`.
- `rex-attach` tracks active desktop tile ownership via `$XDG_RUNTIME_DIR/rex-fleet/pids/<app_id>.pid` (`0600`), reclaiming ownership on `SIGUSR1` (`session::OwnBlock` + `terminal::Resize`) and releasing it on `SIGUSR2` (`session::DisownBlock`).
- Niri (`aspen3`) and OmniWM v0.9.0 (`britton-air`) both project keybindings from Nickel contracts (`base/keymap.ncl`, `base/settings.ncl`, `niri-keybinds.ncl`, `omniwm-keybinds.ncl`) and enforce zero duplicate hotkeys at evaluation time.
- `air-twin-hud-liquid-compute` previously introduced `onix-offload` for shell command offload on `britton-air`; this change extends liquid compute to **interactive Rex sessions, dev server ports, desktop layouts, mobile handoff, and OSC 7577 workspace state** without modifying `pkgs/rex-niri` external Cargo dependencies (`--locked --offline`).

## Decisions

### Decision 1: Cross-OS WM & Desktop Abstraction (`src/wm.rs` + `default.nix`)

**Choice:** Introduce `src/wm.rs` as a thin backend selector (`WmBackend::Niri | WmBackend::OmniWm | WmBackend::None`) while keeping `src/niri.rs` intact for Niri-specific IPC (`event-stream`, `consume-window-into-column`). In `pkgs/rex-niri/default.nix`, set `meta.platforms = lib.platforms.unix`, guard Linux-only tools (`fuzzel`, `libnotify`, `wl-clipboard`, `xdg-utils`) with `lib.optionals stdenv.hostPlatform.isLinux`, provide `choose-gui` on Darwin, and append `openssh` via `--suffix PATH` on Darwin (keeping `/usr/bin/ssh` ahead for macOS Local Network privacy).

**Rationale:** `rex-niri` core logic (control/data WebSockets, SSH tunnels, Port Mesh, snapshot/desk JSON, placement) is pure Rust and identical on Linux and macOS. Only WM queries, menus/prompts (`fuzzel` vs `choose`/`osascript`), browser launch (`xdg-open` vs `/usr/bin/open`), clipboard (`wl-copy` vs `pbcopy`), and notifications (`notify-send` vs `osascript`) differ by OS. On macOS, `runtime_dir()` falls back to `$HOME/Library/Caches/rex-niri` (avoiding read-only `/run/user`) and `local_socket_path()` checks `$HOME/Library/Application Support/rex/server.sock`. Because `omniwmctl` reports Cocoa `bundleId` rather than Wayland `app_id = "rex.*"`, `parse_rex_osc2_title` parses `rex-attach`'s OSC 2 title (`<glyph> [<host>] <session>...`) as a fallback correlation key for `spawn-here`, `pour`, `upload`, `desk`, `open`, and `status`.

### Decision 2: Loopback-Only, Cache-Allowlisted HTTP Port Mesh (`src/port_mesh.rs`)

**Choice:** Run the Port Mesh inside `rex-niri daemon` bound strictly to `127.0.0.1:<REX_NIRI_PORT_MESH_PORT>` (default `18080`, `0` disables). Handle HTTP/1.1 requests and WebSocket upgrades (`101 Switching Protocols` bidirectional TCP splice) purely with Tokio TCP streams:
- `127.0.0.1:<port>` or `localhost:<port>`: `GET /` serves a dark-mode HTML dashboard (HTML-escaping host/session/process metadata) and `GET /api/ports` returns JSON of every live discovered port across reachable hosts.
- `<port>.<host-slug>.localhost` or `<session-slug>.<host-slug>.localhost`: resolves the `Host:` header exclusively against currently live `PortInfo` entries in `fleet_cache`.
- Local targets connect to `127.0.0.1:<port>` (or `[::1]:<port>`); remote SSH targets lazily spawn and cache a loopback SSH forward (`ssh -N -o BatchMode=yes -o StrictHostKeyChecking=yes -o ControlMaster=no -o ControlPath=none -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -L 127.0.0.1:<ephemeral>:<remote_target> <dest>`), tracking active connections via an RAII counter (`active_conns`) so idle tunnels reap after 10 minutes without dropping active long-lived streams or holding the pool lock across SSH setup.
- `status.rs` / `daemon.rs` populate `PortInfo.mesh_url = Some("http://<port>.<host-slug>.localhost:<mesh_port>")` when enabled.

**Rationale & Security Invariant:** Because browsers resolve `*.localhost` natively to `127.0.0.1` without `/etc/hosts` edits or root privileges, multi-host dev servers gain zero-click URLs. Rejecting any `Host:` that is not in `fleet_cache` prevents Port Mesh from ever acting as an open SSRF proxy to arbitrary internal loopback or LAN ports.

### Decision 3: Live Pour-to-Host (`rex-niri pour`) Without Secret Leakage

**Choice:** `rex-niri pour [TARGET_HOST] [--source-host <H>] [--session <S>] [--auto] [--need <CAP>] [--picker] [--dry-run] [--json] [--resume-programs]` resolves the source `(host, session, block)` from explicit flags or the focused `rex.*` WM window, resolves the target host from positional argument, `place` (`--auto`/`--need`), or `fuzzel` (`--picker`), and inspects the source via `session::View`, `terminal::Pwd`, and `terminal::ProgramResumeRecords`. It recreates the session label, normalized CWD (`parse_pwd_to_path`), and multi-pane split structure on `target_host`, optionally re-invoking safe resume commands only when `--resume-programs` is explicitly passed, and opens the new tile.

**Rationale & Security Invariant:** Terminal PTY file descriptors cannot be migrated across kernels, so re-hydrating the session layout, working directory, and explicit OSC 7577 resume commands is the cleanest cross-host transfer model. `ProgramResumeRecords.env` is stripped unconditionally during pour planning so remote credentials/tokens are never copied onto disk or sent to another machine.

### Decision 4: OSC 7577 Workspace Snapshot & Reboot Resurrection (`src/snapshot.rs`)

**Choice:** `rex-niri daemon` persists per-host snapshots atomically (`0600`) to `~/.local/state/rex-niri/snapshots/<host>.json` every 60s and on `session_created` / `session_destroyed` / `session_view_changed` events, recording each session's `label`, per-block `cwd`, and sanitized OSC 7577 `ProgramResumeRecords` argv (explicitly omitting `env` maps). `rex-niri snapshot [HOST]` captures immediately; `rex-niri resurrect [HOST] [--dry-run] [--resume-programs]` diffs the snapshot against live sessions on `HOST` (default `local`) and recreates only missing sessions, quoting argv via `shell_quote_argv` so neither `'` nor `\` is placed inside single quotes (safe in both `fish` and POSIX `sh`/`bash`/`zsh`).

**Rationale & Security Invariant:** Rebooting `aspen3`, `britton-desktop`, or `britton-air` loses in-memory Rex sessions unless state is checkpointed outside the daemon. Diffing by label/session avoids duplicating sessions that survived or already restarted, and omitting `env` guarantees secrets never land in `~/.local/state/rex-niri/snapshots/`.

### Decision 5: Two-Way File Upload (`rex-niri upload`) Over `rex.data.bytes.v1`

**Choice:** Add `upload_file_to_block` (`src/endpoint.rs`) and `rex-niri upload <FILE> [--host <H>] [--session <S>] [--block <B>]`. When target flags are omitted, resolve `(host, session, block)` from the focused `rex.*` WM window. Call `com.superlogical.terminal.upload_begin` with `ref = "upload:<uuid-v4>"`, sanitized basename, and exact byte size (capped at 100 MiB), open `/api/data` with `Sec-WebSocket-Protocol: rex.data.bytes.v1`, send the 17-byte HELLO (`[1] || raw_16B_ticket`), validate the 32-byte `0x81` WELCOME frame, stream binary chunks, and close cleanly so the remote terminal pastes the uploaded path.

**Rationale:** Completes symmetric file transfer alongside `download_begin` (`file://` open bridge) while enforcing the same 100 MiB ceiling and focused-tile ergonomics.

### Decision 6: Follow-Me Desk & Mobile Tailscale Pairing (`src/desk.rs`, `aspen3`, `britton-air`)

**Choice:** `rex-niri desk <save|restore|status> [--json]` inspects open `rex.*` WM windows in visual order, correlates them with fleet status, and writes atomic `0600` `~/.local/state/rex-niri/desk.json` containing ordered `(host, session_label, session_id, block_id, focused)` entries and active Port Mesh URLs. `desk restore` opens/focuses each entry that currently exists on its host, focusing the previously focused tile last.
- On `aspen3`: `noctalia-sections/extras.nix` updates `hooks.session_locked` to run `rex-niri desk save` followed by `rex-niri disown-all`; `niri-keybinds.ncl` binds `Mod+Control+Return` (`spawn-here`), `Mod+R` (`picker`), `Mod+Shift+A` (`next-attention --pair`), `Mod+Control+P` (`pour --picker`), and `Mod+Control+D` (`desk restore`); `niri.nix` adds `^rex\.preview\.` (`#06b6d4`) alongside the 7 per-host colors; `widget.luau` surfaces a `Port Mesh` summary row (`http://127.0.0.1:18080`).
- On `britton-air`: `hud-macos.nix` installs `rexNiri`, exports `REX_NIRI_PORT_MESH_PORT=18080` and `REX_NIRI_ALLOW_REMOTE_OPEN`, and runs `rex-fleet-tunnels` and `rex-niri-daemon` as launchd user agents; `onix-jump-macos.sh` prefers `rex-niri status --json --timeout-ms 900` and `rex-niri open` with fallback to raw `rex`; `omniwm-keybinds.ncl` + `keymap-macos.nix` bind `Option+Control+Return`, `Option+Shift+R`, `Option+Shift+A`, `Option+Control+D`, and `Option+Control+P` with zero hotkey collisions.
- Mobile Rex clients over Tailscale receive resize control cleanly when `session_locked` fires `disown-all` (`SIGUSR2`), yield back when desktop focus returns (`SIGUSR1`), and can beam sessions back to Niri/OmniWM via `client.niri.focus`.

**Rationale:** Preserving desk order in a shared-schema `desk.json` lets the same fleet workspace follow `brittonr` between `aspen3`, `britton-air`, and mobile devices without manual re-tiling.

### Decision 7: Battery/Kiln-Aware Placement, Attention Autopilot, and Preview Tiles

**Choice:**
- `rex-niri place [--need <CAP>] [--json]` (`src/placement.rs`) inspects reachable hosts, local power state (`/sys/class/power_supply/*/status` on Linux, `pmset -g batt` on macOS), built-in capability routing (`p150` -> `britton-desktop`, `rocm`/`gpu` -> `aspen1`/`aspen2`, `macos`/`mlx` -> `britton-air`/`cproof-brittonr`, `fast-build`/`ram` -> `britton-desktop`/`aspen1`, `local` -> `local`, `auto` -> `britton-desktop` on battery else `local`), and optional `$KILN_FLEET_SERVER/v1/placement/capabilities` metadata (bounded 400ms timeout, graceful fallback on offline/error).
- `rex-niri next-attention --pair` opens the top `blocked`/`error` tile and spawns `onix-deck --spawn` if `onix-deck --count` reports pending Decision Cards.
- `rex-niri preview <HOST> <PORT>` opens the Port Mesh URL (falling back to `rex-niri forward`) so paired web previews stand out under `^rex\.preview\.` in Niri.

### Decision 8: Mandatory Security Boundaries

All four security invariants are normative contracts enforced in `pkgs/rex-niri/`:
1. **No open SSRF on Port Mesh**: Loopback bind (`127.0.0.1`) + strict `Host:` matching against live `fleet_cache` ports only.
2. **No secret persistence in snapshots/pours**: `env` vectors from `ProgramResumeRecords` are stripped before writing `snapshots/<host>.json` or executing pours.
3. **Executable extension blocklist on `file://` downloads**: Rejects directory paths, NUL/control bytes, trailing dots/whitespace; enforces case-insensitive `DANGEROUS_FILE_EXTENSIONS` (`.desktop`, `.sh`, `.bash`, `.zsh`, `.fish`, `.exe`, `.bat`, `.cmd`, `.appimage`, `.run`, `.msi`, `.deb`, `.rpm`, `.so`) on BOTH raw URL basename and post-sanitization filename (preserving outer extensions when clamping length); caps streams at 100 MiB in `$XDG_RUNTIME_DIR/rex-open/` (`0700` dir, `0600` files, pruned at 24h / 20 files); never passes raw remote `file://` URLs to `xdg-open`/`open`.
4. **Trust-gated remote `open`/`focus`**: `client.url.open` and `client.niri.focus` allow unattended execution only for `local` and hosts in `REX_NIRI_ALLOW_REMOTE_OPEN`. Untrusted remote hosts require explicit interactive confirmation and return `refused` when declined; `client.niri.focus` also validates `(session_id, block_id)` existence on the target endpoint (`--existing-only`, returning `not_found` if absent) so fabricated IDs cannot spawn shells.

## Risks / Trade-offs

- **No live PTY migration**: `pour` and `resurrect` reconstruct sessions, CWDs, pane counts, and optional OSC 7577 resume commands rather than checkpointing kernel process memory; interactive REPL state inside an un-checkpointed shell does not transfer.
- **On-demand SSH tunnel teardown latency**: Idle Port Mesh SSH tunnels reap after 10 minutes; the next HTTP request after reap incurs one SSH handshake before splicing.
- **Evaluation of Darwin targets on Linux**: `nix eval` for `britton-air` runs on `britton-desktop`; keeping `pkgs/rex-niri/default.nix` free of Linux-only unconditional dependencies is required so `callPackage` evaluates cleanly for `aarch64-darwin`.
- **Conflict-free chord budgets**: Both `niri-keybinds.ncl` and `omniwm-keybinds.ncl` fail evaluation on duplicate chords; binding audits must be re-run whenever new chords are added.
