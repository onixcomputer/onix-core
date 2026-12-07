# Design: aspen3 daily-driver ergonomics and Noctalia fleet cockpit

## Context

aspen3 is a Strix Halo convertible with a detachable USB keyboard cover (`0b05:1a30`), a `Mains` adapter (`AC0`), two UCSI USB-C supplies and a USB4 DEG2 dock that carries an RTX 5080. It also remains a Slurm compute node, an inference host and a Kiln agent host.

Noctalia is pinned at v5.4.1 (`03d144e`). v5 reads `config.toml` plus the state-dir `settings.toml`, defines bars as `bar.<name>` with `start`/`center`/`end` widget-name lists and `widget.<name>` tables, and loads Luau plugins (`plugin.toml` + `.luau`) from `[[plugins.source]]` entries activated by `[plugins].enabled`. Before this change the repository wrote `bar.widgets.left/center/right` arrays of v4 widget tables, which v5 parsed as a bar named `widgets` with invalid lists, and it copied Mic92's plugin files into `~/.config/noctalia/plugins`, which v5 does not scan.

## Decisions

### 1. Battery-only idle suspend

**Choice:** Add `onix.idle.suspend.onBatteryOnly` (default `false`) next to `onix.idle.suspend.enable`. When set, swayidle's suspend timeout runs `idle-suspend-on-battery`, which suspends only when no `Mains`/`USB*` power supply reports `online = 1`. aspen3 sets both options.

**Rationale:** The decision is made at the moment of suspend, so plugging in mid-idle is honored. Other Noctalia hosts keep today's behavior. logind already ignores lid close on external power.

### 2. Power profile follows source transitions

**Choice:** `aspen3-power-profile.service` (oneshot) maps `external && docked` to `performance`, `external || docked` to `balanced`, and otherwise `power-saver`. "Docked" means an authorized Thunderbolt/USB4 device other than a host router (`N-0`) or a `:` service. udev runs the service on every `Mains|USB` supply event and every Thunderbolt device add/remove/change; it also runs at boot. The last applied source state lives in `/run/aspen3-power-profile/last`, and the profile is written only when that state changes.

**Rationale:** Battery capacity events do not match the rule, and identical source states are no-ops, so a profile chosen by hand holds until the next real transition.

### 3. Tablet mode from the keyboard cover

**Choice:** A udev rule on add/remove of USB `PRODUCT=="b05/1a30/*"` starts `aspen3-tablet-mode.service`, which writes `tablet` or `laptop` to `/run/aspen3-tablet-mode/state` only on change. brittonr's user manager watches the file with a path unit; the sync service starts the hidden wvkbd service in tablet mode and stops it in laptop mode. The shared `onix.osk` Home Manager module provides `onix-osk show|hide|toggle` and adds a `keyboard` custom button to the bar.

**Rationale:** wvkbd uses the virtual-keyboard protocol, so it never takes the single input-method slot Earwig uses for dictation. A hidden keyboard with a touch button avoids covering the screen when the tablet is only used for reading or drawing. The system side needs no user session; the user side acts only inside a graphical session.

### 4. External NVMe isolation as an evaluation-time invariant

**Choice:** `optional-usb-nvme.nix` asserts that no service, target, timer, socket or path outside the opt-in group wants/requires/requisites/upholds/binds a storage unit (or activates one via `Unit=`/`Service=`), that group members and the target have no install hooks, and that the mount stays `noauto,nofail`.

**Rationale:** The units are static today and none failed on aspen3 at the time of this change. The 2026-10-28 exit-4 switches came from consumers being started without the disk. An assertion keeps a future module from silently reintroducing that.

### 5. Noctalia v5 bar and plugins

**Choice:** `noctalia-sections/bar.nix` defines `bar.main` (order `["main"]`) plus `widget.*` definitions, and sets `bar.widgets.enabled = false` so the leftover `widgets` bar with its Settings overrides cannot appear next to `main`. `plugins.nix` declares two immutable `path` sources (`brittonr` from `./plugins` with store paths substituted into manifests, `mic92` from the flake input), enables `brittonr/fleet-cockpit`, `mic92/rbw-provider` and `mic92/ssh-askpass`, and sets `auto_update = "none"`. `programs.noctalia.checkConfig = true` replaces the renamed `validateConfig = false`.

**Rationale:** `noctalia config validate` treats unknown v4 keys as warnings, so validation can be on now and still catch type errors in the migrated tables. The remaining sections (`general`, `ui`, `location`, `calendar`, `appLauncher`, `notifications`, `osd`, `controlCenter`, `sessionMenu`, `dock`, `systemMonitor`, `audio`, `brightness`, `network`, `nightLight`, `wallpaper`, `desktopWidgets`) still hold v4 keys that v5 ignores; each needs its own mapping and visual check, so they stay out of scope.

### 6. Cockpit helpers

**Choice:** `fleet-cockpit-status` gathers failed system/user units, swap, `/` and ZFS pool capacity, `ssh-clipboard.service` state, and `kiln-fleet status --format json` (in the background under a 1 s `timeout`) and prints one JSON report or a text summary. Alerts: any failed unit, `/` or a pool above 80 %, swap above 4 GiB, a failed ssh-clipboard, or open Kiln decisions. The `brittonr/fleet-cockpit` widget runs it with `noctalia.runAsync` (argv form, 5 s guard), shows a plain radar glyph while there are no alerts and an error-colored pill with the alert count otherwise, puts the details in the tooltip, opens `onix-jump` on left click and refreshes on right click or IPC.

`onix-jump` collects candidates concurrently (Niri windows, local and `rex hosts` Rex sessions, local Herdr sessions and saved Herdr machines' workspaces, `~/git` repositories, the Kiln cockpit and open decisions), each remote query bounded by `ONIX_JUMP_REMOTE_TIMEOUT` (1 s), and shows them in `fuzzel --dmenu` keyed by row number.

`onix-voice-capture` toggles a `pw-record` capture (16 kHz mono, 300 s cap), transcribes it with `earwig transcribe`, appends every note to `$XDG_STATE_HOME/onix-capture/captures.log`, and routes it to `wl-copy`, a Mneme AsciiDoc import (`project:inbox`) or a `swarm-news` post. Without Earwig, or with `--type`, it prompts for typed text.

**Rationale:** All probing stays in helpers with hard timeouts, so the Luau VM never blocks. `earwig transcribe` produces text on stdout without depending on where the daemon would insert it, and the capture log keeps notes when a destination is unreachable.

## Risks

- `bar.widgets` Settings overrides stop applying. Re-adding widgets through Settings now edits `bar.main`.
- The aspen3 Slurm worker and inference endpoints are unavailable while the machine sleeps on battery.
- Rex hosts must be configured with `rex hosts add` before remote Rex sessions appear; none were configured on aspen3 at the time of this change. Choosing a Rex session opens a Rex client on its server rather than a specific session.
- `kache-rustfs-gc.service` was failed on aspen3 at the time of this change because a `kache gc` child ignored SIGTERM (`stop-sigterm timed out`). That is unrelated to the absent NVMe and belongs to Kache or `modules/kache-rustfs`.

## Alternatives Considered

### Remove the Slurm worker from aspen3

Rejected here. `modules/slurm/lib.nix` lists aspen3 in the node set and the `compute` partition; removing only the import would leave the controller with a permanently DOWN node. That needs a cluster-side change.

### squeekboard

Rejected. It uses input-method-v2, which Earwig already holds for dictation insertion.
