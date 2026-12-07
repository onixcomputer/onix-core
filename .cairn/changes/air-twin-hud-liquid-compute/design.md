## Design

### Layout

The scripts live in `machines/britton-air/hud/`, so shellcheck sees them as ordinary files. `hud-macos.nix` and `liquid-compute.nix` package them with `writeShellApplication` and prepend only `export VAR="${VAR:-default}"` lines, as `noctalia/cockpit.nix` does for `onix-jump`. Each script also carries the same default, so the raw files run as they are in tests. Two internal read-only options share the packages between modules: `onix.airHud.packages` is read by `keymap-macos.nix` for the AeroSpace bindings, and `onix.liquidCompute.package` (`onix-offload`) is read by the HUD for its power item.

### Menu bar

nix-darwin's `services.sketchybar` runs sketchybar as a user LaunchAgent with `hud/sketchybarrc.sh`, behind a generated preamble that exports `ONIX_HUD_ITEM` (the plugin's store path) and `ONIX_HUD_BAR_HEIGHT` (32). Every item runs `onix-hud-item <kind>`:

- `workspace` (left) shows `FOCUSED_WORKSPACE` from AeroSpace's `exec-on-workspace-change`, which triggers `aerospace_workspace_change`, or else asks `aerospace list-workspaces --focused`.
- `cockpit` refreshes every 30 s, on `onix_flow_change` and on wake. It shows `◇` (muted) when nothing is pending, `◆ N` in amber for attention or red for critical, and `⛨` in a calm blue with no label while Flow Shield is on. A left click opens `onix-deck-macos` when cards or Kiln decisions are pending and `onix-jump-macos` otherwise. A right click toggles Flow Shield.
- `power` shows the battery level and `⚡remote` or `local`, from `onix-offload --status --json`. It turns amber at or below 15 % on battery.
- `clock` shows the weekday, date and time, because the native menu bar is hidden.

`_HIHideMenuBar = true` auto-hides the native menu bar so that sketchybar takes its place, and `services.aerospace.settings.gaps.outer.top = 32` keeps tiled windows below the bar.

### Attention report

`fleet-cockpit-macos [--json]` is the twin of `fleet-cockpit-status`. It starts the Kiln query (`curl --max-time 1 $KILN_FLEET_SERVER/v1/decisions`) in the background and runs the local probes in the meantime:

- Flow Shield: `active` is true only if the file says so and its `until` has not passed. Timestamps are parsed as RFC 3339 with or without fractional seconds, and with `Z` or `±HH:MM` offsets.
- Decision Cards: read through `onix-deck-pending-macos`, which validates v1 fields (`id`, `kind`, `title`, `severity`, `proof_status`, `summary`, `actions`, `created_at`), deduplicates by ID, and excludes archived and snoozed cards (`~/.local/state/onix-deck/snoozed.json`) identically to `onix-deck.py`.
- Doctor: `onix-doctor --json` takes more than a second, because of its peer and Underclass probes. The report therefore reads `~/.cache/onix-hud/doctor.json`, and when the cache is missing or older than `FLEET_COCKPIT_DOCTOR_TTL` (120 s) it starts a detached refresh under a `mkdir` lock, which expires after 5 minutes.
- Power from `onix-offload --status --json`, and the workspace from AeroSpace with a 0.5 s cap.

Kiln decisions count as open when they have neither an `answer` nor a `closed_ms`, as in `onix-jump`. The levels are `critical` (a critical card or a failed doctor check, overriding Flow Shield just as on aspen3), `shield` (Flow Shield active with zero critical cards/failures), `attention` (anything else pending) and `ok`. `attention` is cards plus open decisions plus doctor warnings; `pending` is cards plus open decisions, and the cockpit's click uses it to choose the deck. With fixture state the report finishes in about 50 ms.

### Palette

`onix-jump-macos` keeps `onix-jump`'s table (`key<TAB>label<TAB>kind<TAB>args`) and gathers each source concurrently with a 1 s cap per remote query:

- AeroSpace windows from `aerospace list-windows --all --json` (`window-id`, `app-name`, `window-title`);
- local Rex sessions, plus every fleet Rex server: `ssh://brittonr@britton-desktop`, `aspen3`, `aspen1`, and the Mac Pro's shared `ssh://root@britton-mac-pro/run/rex/server.sock`;
- local Herdr sessions, saved Herdr machines, and the `kiln` session on each Kiln agent host with slots (`kiln.agents`, currently britton-desktop and aspen3);
- repositories under `~/git`, the Kiln cockpit (`kiln.consoleUrl`) and open Kiln decisions;
- Decision Cards, labelled `card [severity] title — project`.

A choice opens a new kitty window from the pinned `kitty.app` (`open -na … --args`) with absolute tool paths, because kitty starts in launchd's environment. A card follows `actions.jump_target` when that is a URL, `kiln`, `rex:<target>`, `herdr:<ssh target>[#session]` or a directory. Otherwise the card opens its `worktree_path`, then its `diff_path` in `less`, then the card itself. The menu is `choose -i` (its 0-based index maps back to the row key) unless stdout is a terminal or `choose` is missing, in which case `fzf` is used; `ONIX_JUMP_UI` overrides this. `onix-deck-macos` runs `onix-jump-macos --deck`, which keeps only cards, Kiln decisions and the cockpit.

### Flow Shield

`onix-flow-macos` writes the shared contract `{"schema_version":1,"active":…,"since":…,"until":…,"reason":"manual|focus"}` through a temporary file and `mv`. Re-enabling an active shield preserves `since` and updates `until` and `reason`. `on --minutes N` sets `until` to N minutes from now. `off` preserves `since`, sets `active: false` with `until` set to the moment the shield ended, and builds a deterministic three-line Return Brief distinguishing cards created since the shield went on from older pending cards. `status --json` emits `queued` matching Linux `onix-flow`. The brief goes to stdout and to `osascript display notification`. Every change runs `sketchybar --trigger onix_flow_change`. The shield mutes only the HUD (leaving critical cards and failed doctor checks visible), because macOS Focus modes cannot be switched from a command without a user-made Shortcut.

### Keys

`aerospace-keybinds.ncl` adds `Mod+Slash` (`alt-slash`) for `onix-jump-macos` and `Mod+Shift+F` (`alt-shift-f`) for `onix-flow-macos toggle`, the same chords as aspen3's Niri. Neither is bound elsewhere in the projection, and keymap-macos.nix's existing assertions reject duplicate chords and any binding of Herdr's `alt-space` prefix.

### onix-doctor

`fleet-cli.nix` evaluates `fleet.ncl` with `inputs.self.packages.${system}.wasm-plugins`, which aarch64-darwin cannot provide here, because the laptop is evaluated on britton-desktop. `hud-macos.nix` therefore calls that module with `inputs.self.packages.aarch64-darwin.wasm-plugins` replaced by the x86_64-linux plugins, as `keymap-macos.nix` does. britton-air then gets the same `onix-doctor`, `fleet-attach` and `fx` as every other host, and the script is not copied. `onix-doctor` already has macOS branches for memory, launchd agents and ssh-clipboard.

### Offload

`onix-offload [options] [--] COMMAND…`:

- Power: `ONIX_OFFLOAD_POWER` (`battery` or `ac`), else `pmset -g batt` (`'Battery Power'` means battery), else `unknown`, which is treated like AC.
- Target: `--host` wins. Otherwise `--arch`, or any argument naming `aarch64-linux`, `aarch64-unknown-linux` or MLX (`mlx`, `mlx_lm`, `mlx-lm`), selects britton-mac-pro; everything else goes to britton-desktop. Both are the tailnet SSH aliases from `configuration.nix`, so offloads reuse their ControlMaster connection, `framework` key and pinned host keys, and an assertion requires the aliases to exist.
- Placement: `--auto` (the default) probes the target with `ssh -o BatchMode=yes -o ConnectTimeout=2 -- … true` only on battery (and skips the SSH probe during `--dry-run` unless `--probe` is explicitly passed, reporting `reachable: "unknown"`), running locally on AC or when the probe fails. `--remote` and `--host` fail with status 125 when the target is unreachable. `--local` runs the command as it is. Syncability checks are deferred until remote sync is actually selected.
- Path: the physical working directory under `ONIX_OFFLOAD_GIT_ROOT` (`~/git`) maps to the same relative path under the remote account's `~/git`; anywhere else maps to the remote home. When the remote checkout's `HEAD` differs from the local one, or the local tree has changes, a one-line notice goes to stderr.
- `--sync` streams `git ls-files -z --cached --others --exclude-standard` (existing regular files and symlinks only, skipping gitlink/submodule directories and reserved paths) through `tar --no-recursion --null` into the remote path, but only when that path is absent or tracked by an owner-only NUL-delimited manifest stored OUTSIDE the mirrored working tree (`~/.local/state/onix-offload/manifests/<slug>-<hash>.manifest`, mode `0600`). The remote receiver reads the previous manifest before extracting, validates every tar member (rejecting absolute paths, `..`, reserved `.git` / manifest names, and symlinks escaping or traversed inside the mirror root), extracts with `--no-same-owner --no-same-permissions --unlink-first`, and validates every deletion path against the canonical mirror root without following symlinks. An existing remote checkout is never overwritten: sync says so and the command runs in that checkout.
- Remote execution: both `britton-desktop` and `britton-mac-pro` offload as unprivileged `brittonr`. The remote functions (`offload_validate_relpath`, `offload_remote`, `offload_sync`) are sent as `declare -f` plus a `printf %q` call, base64-encoded inside `bash -c 'eval "$(printf %s … | base64 -d)"'`. That word passes unchanged through fish (brittonr's login shell on the fleet) and bash. The remote side `cd`s into the path, applies `direnv exec` when `--direnv` is given and `.envrc` exists, and runs `systemd-run --user --scope --slice=agents.slice` when available (falling back to system scope only if UID 0). It then `exec`s the command, so `ssh` returns the command's status. `--slice none` skips systemd.
- TTY: `-t` when stdin and stdout are terminals and the host is not in `ONIX_OFFLOAD_NOPTY_HOSTS` (the Mac Pro), else `-T`. `--tty` and `--no-tty` override this.
- `--status [--json]` reports the power source, battery level and the offload default without probing anything. `--dry-run [--json]` prints the decision, target, mapped path and the exact remote command without SSHing unless `--probe` is passed.

The wrappers are `offload` (`onix-offload`), `ocargo` (`--direnv -- cargo`), `onx` (`-- nix`) and `oomp` (`-- omp`). They are ordinary executables, so they work from fish and any other shell.

## Verification

1. `shellcheck -s bash` on every `.sh` under `machines/britton-air/`, and on the generated texts of all six packages and the sketchybarrc as evaluated for aarch64-darwin.
2. Smoke tests with a temporary `HOME`/`XDG_STATE_HOME` and stub `ssh` (which runs the remote word through `fish -c` under a separate remote home), `aerospace`, `rex`, `herdr`, `sketchybar` and `onix-doctor`:
   - `onix-offload`: power status, AC and battery decisions, aarch64 and MLX routing, the remote working directory, `agents.slice` placement, exit status 7 propagated, local fallback when unreachable, `--remote` failing with 125, sync of a new mirror, deletion on resync, sync refused onto an existing checkout, and the home mapping outside `~/git`.
   - `fleet-cockpit-macos` and `onix-flow-macos`: the doctor cache filled in the background, Kiln reachable on loopback and unreachable, the shield level while active, expiry through `until`, critical cards, the Return Brief, and toggling.
   - `onix-jump-macos --list` and `--deck --list`, plus an fzf selection that focuses an AeroSpace window.
   - `onix-hud-item` for every item, both mouse buttons, and the shield rendering.
3. `nix eval` of `darwinConfigurations.britton-air.config.system.build.toplevel.drvPath`. The same evaluation shows `services.sketchybar.enable = true`, no failed assertions, `alt-slash` and `alt-shift-f` bound to the store paths, `alt-space` unbound, `gaps.outer.top = 32`, `_HIHideMenuBar = true`, and the new home packages.
