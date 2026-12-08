# Liquid Compute Fabric Specification

## Purpose

Provide seamless cross-surface terminal, dev-server port, workspace state, file transfer, placement, and desktop-mobile handoff continuity across `aspen3` (Niri + Noctalia), `britton-air` (OmniWM), compute hosts (`britton-desktop`, `aspen1`, `aspen2`, `cproof-brittonr`), and mobile Rex clients over Tailscale.

## Requirements

### Requirement: Cross-OS WM and desktop abstraction supports Niri and OmniWM

r[onix.liquid-compute.wm.abstraction] `pkgs/rex-niri` MUST build on both Linux and macOS (`lib.platforms.unix`), wrapping Linux-only runtime binaries (`fuzzel`, `libnotify`, `wl-clipboard`, `xdg-utils`) only on Linux, adding `choose-gui` on Darwin, and appending `openssh` via `--suffix PATH` on Darwin (preserving `/usr/bin/ssh` precedence). `src/wm.rs` MUST auto-detect `Niri` (`NIRI_SOCKET` or `$XDG_RUNTIME_DIR/niri.wayland-*.sock`), `OmniWm` (`omniwmctl` on macOS), or `None`, MUST unify window listing, focused window inspection (with `parse_rex_osc2_title` fallback for Cocoa windows), focus dispatch, menus/prompts (`fuzzel` vs `choose`/`osascript`), desktop opening (`xdg-open` / `open`), clipboard writes (`wl-copy` / `pbcopy`), and notifications (`notify-send` / `osascript`) while preserving all `src/niri.rs` behavior on Linux, and MUST use `$HOME/Library/Caches/rex-niri` and `$HOME/Library/Application Support/rex/server.sock` on macOS when `XDG_RUNTIME_DIR` is unset.

#### Scenario: Backend selection across aspen3 and britton-air

- GIVEN a Linux session with `NIRI_SOCKET` or `niri.wayland-*.sock` present
- WHEN `rex-niri` queries or focuses windows
- THEN it MUST select the `Niri` backend and preserve `niri msg -j` semantics
- AND GIVEN a macOS session with `omniwmctl` available on `PATH`
- WHEN `rex-niri` queries or focuses windows
- THEN it MUST select the `OmniWm` backend, correlate Cocoa windows via `parse_rex_osc2_title`, and route menus/prompts/browser/clipboard/notifications through `choose`, `osascript`, `open`, and `pbcopy`

### Requirement: Zero-click Port Mesh exposes live dev ports on loopback

r[onix.liquid-compute.port_mesh.loopback_allowlist] `rex-niri daemon` MUST start an HTTP/1.1 + WebSocket upgrade Port Mesh server bound strictly to `127.0.0.1:<port>` where `<port>` comes from `REX_NIRI_PORT_MESH_PORT` (default `18080`, `0` disables). It MUST serve a port dashboard at `GET /` and JSON inventory at `GET /api/ports` on `127.0.0.1` / `localhost`, MUST route `<port>.<host-slug>.localhost` and `<session-slug>.<host-slug>.localhost` to live discovered ports in `fleet_cache` (direct TCP for local ports, lazy cached loopback SSH tunnels reaped after 10 minutes idle and on shutdown for remote ports), and MUST populate `PortInfo.mesh_url` when enabled.

#### Scenario: Remote dev port accessed via Port Mesh

- GIVEN `aspen1` reports listening port `3000` in `fleet_cache` and Port Mesh is listening on `127.0.0.1:18080`
- WHEN a client sends an HTTP or WebSocket upgrade request with `Host: 3000.aspen1.localhost:18080`
- THEN `rex-niri daemon` MUST establish or reuse a loopback SSH tunnel to `aspen1` port `3000` and proxy the connection
- AND `PortInfo.mesh_url` in `rex-niri status --json` MUST equal `http://3000.aspen1.localhost:18080`

### Requirement: Live Pour-to-Host rehydrates sessions across hosts

r[onix.liquid-compute.pour.session_rehydrate] `rex-niri pour [TARGET_HOST]` MUST resolve the source `(host, session, block)` from explicit `--source-host` / `--session` flags or the currently focused `rex.*` WM window, resolve the target host from `TARGET_HOST`, `--auto`/`--need` (`place`), or `--picker`, query `session::View`, `terminal::Pwd`, and `terminal::ProgramResumeRecords` (with `env` stripped), and recreate the session label, normalized CWD, and multi-pane block count on the target host before opening its tile. `--dry-run` MUST emit the plan without mutating either host.

#### Scenario: Multi-pane focused session poured to workstation

- GIVEN a focused `rex.*` window on `aspen3` whose session has 2 panes and CWD `/home/brittonr/git/onix-core`
- WHEN the operator runs `rex-niri pour britton-desktop`
- THEN `rex-niri` MUST create a matching session on `britton-desktop` with the same label, normalized CWD, and 2 panes
- AND it MUST open the resulting tile in the active WM without copying `ProgramResumeRecords.env`

### Requirement: OSC 7577 workspace snapshots and reboot resurrection

r[onix.liquid-compute.resurrect.osc7577] `rex-niri daemon` MUST write atomic mode-`0600` per-host snapshots to `~/.local/state/rex-niri/snapshots/<host>.json` every 60 seconds and on `session_created`, `session_destroyed`, and `session_view_changed` events, recording each session's `label`, per-block `cwd`, and sanitized `ProgramResumeRecords` argv. `rex-niri snapshot [HOST]` MUST trigger an immediate snapshot, and `rex-niri resurrect [HOST] [--dry-run] [--resume-programs]` MUST diff the saved snapshot against live sessions on `HOST` and recreate only missing sessions.

#### Scenario: Reboot recovery skips live sessions and recreates missing ones

- GIVEN `~/.local/state/rex-niri/snapshots/local.json` contains sessions `alpha` and `beta`
- AND after reboot `local` currently has only session `alpha` running
- WHEN the operator runs `rex-niri resurrect local`
- THEN `alpha` MUST NOT be duplicated
- AND `beta` MUST be recreated with its recorded label, CWD, and pane split count

### Requirement: Two-way file upload streams bytes over rex.data.bytes.v1

r[onix.liquid-compute.upload.bytes_stream] `rex-niri upload <FILE> [--host <H>] [--session <S>] [--block <B>]` MUST resolve the target from flags or the focused `rex.*` WM window, invoke `com.superlogical.terminal.upload_begin` with `ref` `upload:<uuid-v4>`, sanitized filename, and exact byte size (capped at 100 MiB), stream the file over `rex.data.bytes.v1` after verifying the `0x81` WELCOME frame, and reject files exceeding 100 MiB before streaming.

#### Scenario: Upload from focused window

- GIVEN a focused `rex.britton-desktop.work` window and a readable 4 KiB file `notes.txt`
- WHEN the operator runs `rex-niri upload notes.txt`
- THEN `rex-niri` MUST call `com.superlogical.terminal.upload_begin` on that `(session, block)` and stream the 4 KiB payload over `rex.data.bytes.v1`

### Requirement: Follow-Me Desk preserves open fleet layout across surfaces

r[onix.liquid-compute.desk.continuity] `rex-niri desk save` MUST record all open `rex.*` WM windows in visual order—capturing `(host, session_label, session_id, block_id, focused)` and active Port Mesh URLs—into atomic mode-`0600` `~/.local/state/rex-niri/desk.json`. `rex-niri desk restore` MUST open or focus each saved `(host, session, block)` entry that currently exists on its host and focus the previously focused tile last; `rex-niri desk status [--json]` MUST report the saved desk without mutating windows.

#### Scenario: Save on aspen3 and restore on britton-air

- GIVEN `desk.json` contains three `rex.*` tiles where tile 2 had `focused: true`
- WHEN `rex-niri desk restore` runs on another host with the same fleet reachable
- THEN all live saved tiles MUST be opened or focused
- AND tile 2 MUST receive final WM focus

### Requirement: aspen3 Niri and Noctalia integration wires all Liquid Compute phases

r[onix.liquid-compute.aspen3.noctalia_wiring] `inventory/home-profiles/brittonr/noctalia/` MUST export `REX_NIRI_PORT_MESH_PORT = "18080"` and `REX_NIRI_ALLOW_REMOTE_OPEN = "britton-desktop,aspen1,aspen2,britton-air,cproof-brittonr"` in both `home.sessionVariables` and `rex-niri-daemon.service`, MUST define a cyan (`#06b6d4`) Niri `window-rule` for `^rex\.preview\.` alongside the per-host `^rex\.<host>\.` rules, MUST bind collision-free chords (`Mod+Control+Return` -> `spawn-here`, `Mod+R` -> `picker`, `Mod+Shift+A` -> `next-attention --pair`, `Mod+Control+P` -> `pour --picker`, `Mod+Control+D` -> `desk restore`), MUST render a Port Mesh summary row in `widget.luau` using `PortInfo.mesh_url`, and MUST configure Noctalia `hooks.session_locked` to run `rex-niri desk save` before `rex-niri disown-all`.

#### Scenario: Noctalia and Niri validation gates

- GIVEN the updated `inventory/home-profiles/brittonr/noctalia/` configuration
- WHEN `noctalia plugins lint`, `nickel export` duplicate-chord check, and `aspen3` `home.activationPackage` (`niri-config-validate` + `noctalia config validate`) run
- THEN all checks MUST exit 0 with zero duplicate bindings and zero plugin warnings

### Requirement: britton-air OmniWM integration matches aspen3 Liquid Compute parity

r[onix.liquid-compute.britton_air.omniwm_wiring] `machines/britton-air/` MUST install `rexNiri` via `hud-macos.nix`, expose `REX_NIRI_ALLOW_REMOTE_OPEN = "aspen3,britton-desktop,aspen1,aspen2,cproof-brittonr"` and `REX_NIRI_PORT_MESH_PORT = "18080"`, run `rex-fleet-tunnels` (`rex-niri tunnels`) and `rex-niri-daemon` (`rex-niri daemon`) as macOS launchd user agents, update `hud/onix-jump-macos.sh` to prefer `rex-niri status --json --timeout-ms 900` and `rex-niri open` with `rex` CLI fallback, and add collision-free OmniWM chords (`Option+Control+Return`, `Option+Shift+R`, `Option+Shift+A`, `Option+Control+D`, `Option+Control+P`) in `omniwm-keybinds.ncl` and `keymap-macos.nix`.

#### Scenario: OmniWM keybind contract stays collision-free

- GIVEN `machines/britton-air/omniwm-keybinds.ncl`
- WHEN it is exported via Nickel and checked against existing bindings and `herdrPrefix`
- THEN zero duplicate hotkeys and zero `herdrPrefix` collisions MUST occur

### Requirement: Mobile Rex clients pair seamlessly over Tailscale

r[onix.liquid-compute.mobile.tailscale_pairing] Screen lock (`rex-niri disown-all` / `SIGUSR2`) MUST call `session::DisownBlock` across active local `rex-attach` processes so mobile Rex clients over Tailscale acquire clean PTY resize ownership without stale desktop viewport clamping. Regaining WM focus on a `rex.*` tile (`SIGUSR1`) MUST reclaim ownership via `session::OwnBlock` + `terminal::Resize`, and mobile `client.niri.focus` MUST focus or open the target session on the desktop once trust- and existence-gated.

#### Scenario: Desktop locks and unlocks around mobile session use

- GIVEN an active `rex-attach` tile on `aspen3`
- WHEN the session locks and `rex-niri disown-all` fires
- THEN `rex-attach` MUST send `session::DisownBlock` so a mobile Rex client can resize the block freely
- AND WHEN the user unlocks and focuses the `rex.*` tile, the daemon MUST send `SIGUSR1` to reclaim block ownership

### Requirement: Battery- and Kiln-aware placement routes intent automatically

r[onix.liquid-compute.placement.battery_kiln] `rex-niri place [--need <CAP>] [--json]` MUST probe reachable Rex hosts, detect local AC/battery power (`/sys/class/power_supply/*/status` on Linux, `pmset -g batt` on macOS), apply capability routing (`p150` -> `britton-desktop`, `rocm`/`gpu` -> `aspen1`/`aspen2`, `macos`/`mlx` -> `britton-air`/`cproof-brittonr`, `fast-build`/`ram` -> `britton-desktop`/`aspen1`, `local` -> `local`, `auto` -> `britton-desktop` on battery or `local` on AC), optionally consult `$KILN_FLEET_SERVER/v1/placement/capabilities` within a 400ms timeout with graceful fallback, and emit `{recommended_host, reason, on_battery, candidates}`.

#### Scenario: Unplugged laptop defaults auto intent to desktop

- GIVEN `aspen3` is running on battery and `britton-desktop` is reachable
- WHEN `rex-niri place --need auto --json` runs
- THEN `on_battery` MUST be `true` and `recommended_host` MUST select `britton-desktop`

### Requirement: Attention Autopilot pairs blocked agents with Decision Cards

r[onix.liquid-compute.autopilot.attention_pair] `rex-niri next-attention --pair` MUST open or focus the highest-priority `blocked` or `error` Rex session and, when `onix-deck` is installed and `onix-deck --count` is greater than zero, MUST spawn `onix-deck --spawn` alongside the focused agent tile.

#### Scenario: Blocked session with waiting Decision Card

- GIVEN at least one Rex session is `blocked` and `onix-deck --count` returns `2`
- WHEN the operator triggers `rex-niri next-attention --pair`
- THEN the blocked Rex session MUST be opened/focused and `onix-deck --spawn` MUST launch

### Requirement: Web Preview tiles launch Port Mesh previews cleanly

r[onix.liquid-compute.preview.tiles] `rex-niri preview <HOST> <PORT>` MUST resolve the Port Mesh URL for `(HOST, PORT)` when Port Mesh is active—falling back to `rex-niri forward <HOST> <PORT>` when Port Mesh is disabled or unavailable—and open the preview via the platform desktop target.

#### Scenario: Preview fallback when Port Mesh is disabled

- GIVEN `REX_NIRI_PORT_MESH_PORT=0`
- WHEN `rex-niri preview aspen1 3000` runs
- THEN it MUST fall back to `rex-niri forward aspen1 3000` instead of failing

### Requirement: Security — Port Mesh forbids open SSRF

r[onix.liquid-compute.security.port_mesh_no_ssrf] The Port Mesh HTTP proxy MUST bind exclusively to `127.0.0.1` and MUST reject any request whose `Host:` header does not resolve to an active `(host, port)` pair currently present in `fleet_cache` (except the loopback `/` and `/api/ports` dashboard on `127.0.0.1` or `localhost`). Requests targeting unlisted ports, non-`.localhost` domains, or unknown hosts MUST fail with an HTTP 4xx/404 response and MUST NOT open TCP sockets or SSH tunnels.

#### Scenario: Arbitrary unlisted port rejected

- GIVEN port `9222` on `local` is NOT in `fleet_cache`
- WHEN a request arrives with `Host: 9222.local.localhost:18080`
- THEN Port Mesh MUST reject the request without connecting to `127.0.0.1:9222`

### Requirement: Security — Snapshots and pours never persist environment secrets

r[onix.liquid-compute.security.snapshot_no_env_secrets] `ProgramResumeRecords.env` MUST be stripped before serializing `~/.local/state/rex-niri/snapshots/<host>.json` (mode `0600`) and before executing default `rex-niri pour` or `rex-niri resurrect` operations. No environment variables from source shells or agent processes MAY be written to snapshot files.

#### Scenario: Resume record with secret environment variable

- GIVEN `terminal::ProgramResumeRecords` returns a record containing `env: ["API_KEY=secret-value"]`
- WHEN `rex-niri daemon` or `rex-niri snapshot` writes `snapshots/local.json`
- THEN the persisted JSON file MUST NOT contain `API_KEY` or `secret-value` and MUST have mode `0600`

### Requirement: Security — Remote file:// bridge enforces executable extension blocklist

r[onix.liquid-compute.security.download_extension_blocklist] Remote `file://` URLs delivered via `client.url.open` MUST NEVER be passed directly to `xdg-open` or `open`. `parse_file_open_url` and `validate_safe_download_filename` MUST reject directory URLs, NUL/control bytes, and trailing dots or whitespace, MUST validate BOTH the raw basename and the post-sanitization filename case-insensitively against `DANGEROUS_FILE_EXTENSIONS` (`.desktop`, `.sh`, `.bash`, `.zsh`, `.fish`, `.exe`, `.bat`, `.cmd`, `.appimage`, `.run`, `.msi`, `.deb`, `.rpm`, `.so`), and MUST preserve outer extensions during length truncation. Downloads MUST stream via `com.superlogical.terminal.download_begin` + `rex.data.bytes.v1` into `$XDG_RUNTIME_DIR/rex-open/` (`0700` dir, `0600` file, capped at 100 MiB and pruned at 24h / 20 files).

#### Scenario: Long-name truncation and trailing-dot bypasses blocked

- GIVEN a `client.url.open` request for `file:///tmp/<88 chars>.desktop.12345678901234567` or `file:///tmp/payload.sh.`
- WHEN `rex-niri daemon` validates the URL
- THEN it MUST refuse both requests before confirmation or download

### Requirement: Security — Remote open and focus are trust- and existence-gated

r[onix.liquid-compute.security.trust_gated_remote_actions] Remote `client.url.open` and `client.niri.focus` requests MUST execute unattended ONLY for `local` and hosts explicitly named in `REX_NIRI_ALLOW_REMOTE_OPEN`. Requests from untrusted or unlisted hosts MUST prompt for interactive confirmation and return `refused` if declined or cancelled. Furthermore, `client.niri.focus` MUST verify that `(session_id, block_id)` exists on the host endpoint (`--existing-only`, returning `not_found` if absent) and MUST NEVER spawn a shell for a fabricated session ID.

#### Scenario: Untrusted host and fabricated session rejected

- GIVEN `instantfill-vm` is not listed in `REX_NIRI_ALLOW_REMOTE_OPEN`
- WHEN `instantfill-vm` sends `client.niri.focus` or `client.url.open` and confirmation is declined
- THEN the daemon MUST return `refused` without focusing or opening anything
- AND WHEN any host sends `client.niri.focus` for a nonexistent `session_id`
- THEN the daemon MUST return `not_found` without spawning a new terminal window
