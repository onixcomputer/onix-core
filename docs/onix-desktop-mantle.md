# OnixOS Desktop (Mantle-Native)

Operator runbook for the zero-Nix Nickel desktop manifest (`modules/onix-desktop/onix-desktop.ncl`), native zero-Home-Manager OnixOS desktop service (`onixos/services/onix-desktop.ncl`), pure-Nickel `mantle.home-manifest.v1` user home manifest (`modules/onix-home/brittonr.ncl`), and typed Lattice verification workflow (`workflows/onix-desktop-verify.ncl`).

## Architecture

Desktop theme tokens, command palette actions, and Niri keybindings are defined once in pure Nickel (`.ncl`, zero Nix expressions, zero POSIX shell scripts) and consumed directly by NixOS Home Manager, native OnixOS `systemd-host` builds, and transactional `mantle home` activation with zero duplication:

| Source-of-Truth Contract | Owns | NixOS Home Manager (legacy bridge) | Zero-Nix Mantle & OnixOS Native Path |
| --- | --- | --- | --- |
| `inventory/home-profiles/brittonr/base/design-tokens.ncl` | 11 WCAG 2.1 contrast-verified theme packs, ANSI16, geometry, wallpaper tokens | `design-tokens.nix` evaluates via `lib/wasm.nix` and builds per-pack bundles; `onix-theme.nix` packages `onix-theme` | Imported directly by `modules/onix-desktop/onix-desktop.ncl`, `onixos/services/onix-desktop.ncl`, and `modules/onix-home/brittonr.ncl` |
| `inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl` | 7 Cockpit categories, 52 typed actions, capability probes, execution modes | `cockpit.nix` writes `cockpit-manifest.json` and packages `onix-menu` (`writeNuBin`) | Published to `/etc/onix/cockpit-manifest.json` (`onix-desktop.ncl`) and `~/.config/onix/cockpit-manifest.json` (`brittonr.ncl`) |
| `inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl` | 19 Niri action, spawn, and raw binding groups (129 chords) | `lib/niri-keybinds.nix` renders Niri KDL and `niri-keybinds.json` for `onix-keys` (`writeNuBin`) | Published to `/etc/onix/niri-keybinds.json` and rendered directly to pure-Nickel KDL (zero `sh -c`) in `~/.config/niri/onix-desktop-bindings.kdl` |
| `modules/onix-desktop/onix-desktop.ncl` | Unified `onix.desktop.mantle.v1` manifest (`meta`, `themes`, `cockpit`, `keybinds`, `packages`, `checks`) | Not required by Nix eval | Direct Mantle entrypoint (`mantle eval`, `mantle workflow project-checks`) and imported by `onix-desktop.ncl` & `brittonr.ncl` |
| `onixos/services/onix-desktop.ncl` | Native zero-Nix OnixOS `systemd-host` desktop service (`onix.ServiceModule`) | Not used on NixOS | Emits `/etc/onix/{cockpit-manifest,niri-keybinds,design-tokens}.json`, `/etc/onix-desktop/home-manifest.json`, `noctalia-niri-sync.{path,service}`, and `onix-theme-seed.service` |
| `modules/onix-home/brittonr.ncl` | Pure-Nickel `mantle.home-manifest.v1` user home manifest for `brittonr` | Replaced by `mantle home` | Direct transactional user activation via `mantle home plan\|diff\|apply\|rollback` |
| `onixos/tests-onix-desktop.ncl` | Pure-Nickel test suite for `onix-desktop.ncl` & `brittonr.ncl` (wired into `onixos/tests.ncl` as `onix_desktop_suite`) | Not required by Nix eval | Verifies `aspen3` & `britton-desktop` profiles, `onix.host.merge` compatibility with `greetd-niri`, zero drift, and fail-closed contract negatives |

### Graduation Status (Honest Scope)

- **Native OnixOS host service (`onixos/services/onix-desktop.ncl`):** Implements the strict `onix.ServiceModule` / `onix.host.HostOutput` contract with typed `roles.host` settings (`session_user`, `default_pack`, `host_profile` in `["aspen3", "britton-desktop"]`, `enable_theme_seed`, `enable_noctalia_sync`), zero Nix packages, zero POSIX shell scripts, and conflict-free merging alongside `onixos/services/greetd-niri.ncl`.
- **Native user home manifest (`modules/onix-home/brittonr.ncl`):** Declares the canonical `mantle.home-manifest.v1` user environment directly from the four pure-Nickel SSOTs across all three ownership tiers (`immutable`, `reactive`, `seeded`), systemd user units, `aspen-vault-socket` credentials (zero plaintext secrets), pure-argv `reload_hooks` (zero `sh -c`), and `preflight_workflow = "workflows/onix-desktop-verify.ncl"`.
- **Coexistence during cutover:** Existing NixOS Home Manager hosts continue evaluating the exact same `.ncl` SSOTs and pure-Nushell binaries (`onix-menu.nu`, `onix-keys.nu`, `onix-theme.nu`) while OnixOS hosts transition user-space file/unit activation to `mantle home` with zero palette, menu, or keybind drift.

## Native OnixOS Service (`onixos/services/onix-desktop.ncl`)

Typed `roles.host` settings enforced by Nickel contracts (fail-closed on `root`, unknown packs, or unsupported profiles):

| Setting | Contract | Default | Purpose |
| --- | --- | --- | --- |
| `session_user` | Unprivileged `UnixName` (`root` forbidden) | `"brittonr"` | Interactive user owning the projected `mantle.home-manifest.v1` and `onix-theme-seed.service` |
| `default_pack` | Member of `design-tokens.ncl` `packOrder` (11 packs) | `"op-xy"` | Active WCAG-verified theme pack written to `/etc/onix/design-tokens.json` and projected configs |
| `host_profile` | `"aspen3"` \| `"britton-desktop"` | `"aspen3"` | Selects workstation profile (`eDP-1` vs `current` brightness target, environment metadata) |
| `enable_theme_seed` | `Bool` | `true` | Emits `onix-theme-seed.service` (`Type=oneshot`, `WantedBy=graphical-session-pre.target`) |
| `enable_noctalia_sync` | `Bool` | `true` | Emits `noctalia-niri-sync.path` (`%h/.config/niri/noctalia.kdl`) and `noctalia-niri-sync.service` (`ConditionEnvironment=NIRI_SOCKET`) |

Emitted `output.host` surfaces:
- **`/etc/onix/cockpit-manifest.json`** — serialized `onix-cockpit.ncl` (fallback read by `onix-menu`).
- **`/etc/onix/niri-keybinds.json`** — serialized `niri-keybinds.ncl` (fallback read by `onix-keys`).
- **`/etc/onix/design-tokens.json`** — serialized `design-tokens.ncl` catalog with `defaultPack` set to `default_pack`.
- **`/etc/onix-desktop/home-manifest.json`** — validated `mantle.home-manifest.v1` JSON projection for `session_user` (intentionally omits repo-local `preflight_workflow` so `mantle home apply /etc/onix-desktop/home-manifest.json` works cleanly on deployed hosts without an `onix-core` checkout).
- **User units:** `noctalia-niri-sync.path`, `noctalia-niri-sync.service`, and `onix-theme-seed.service`.

## User Home Manifest (`modules/onix-home/brittonr.ncl`)

Conforms strictly to `mantle.home-manifest.v1` (`schema = "mantle.home-manifest.v1"`, `version = 1`, `user = "brittonr"`):

### 3-Tier File Ownership

| Tier | Behavior in `mantle home` | Managed Paths |
| --- | --- | --- |
| `immutable` (`0444`) | Declarative read-only SSOT JSON projections atomically swapped on change; unmanaged conflicts fail closed | `.config/onix/cockpit-manifest.json`, `.config/onix/niri-keybinds.json`, `.config/onix/desktop-manifest.json`, `.config/onix/design-tokens-catalog.json` |
| `reactive` (`0644`) | Atomically updated configs paired with early-cutoff `reload_hook`s (hook runs **only** when the file's BLAKE3 digest changes) | `.config/niri/onix-desktop-bindings.kdl` (`niri-reload`), `.config/fuzzel/onix-cockpit.ini` (`onix-theme-seed`), `.config/helix/onix-theme-meta.json` (`onix-theme-seed`) |
| `seeded` (`0644`) | Write-once mutable user configs (`SeedSkip` if already present; zero `*.hm-bak` backup collisions) | `.config/onix-theme/preferences.json`, `.config/onix/local-overrides.kdl` |

### User Units, Credentials & Reload Hooks

- **`user_units`** (materialized under `~/.config/systemd/user/`): `noctalia-niri-sync.path`, `noctalia-niri-sync.service` (`ConditionEnvironment=NIRI_SOCKET`), `onix-theme-seed.service` (`graphical-session-pre.target`).
- **`credentials`** (zero plaintext secrets; brokered over `aspen-vault-socket`): `swarm_news_key` (`swarm-news.service`) and `kiln_client_token` (`kiln-fleet-agent.service`).
- **`reload_hooks`** (pure typed argv, zero `sh -c` / `bash -c`):
  - `niri-reload = ["niri", "msg", "action", "load-config-file"]`
  - `onix-theme-seed = ["onix-theme", "seed", "--quiet"]`
- **`preflight_workflow`**: `"workflows/onix-desktop-verify.ncl"`.

## Operator Commands

### 1. Transactional User Home Management (`mantle home`)

Run from the repository root (pass `--home <dir>` / `--state-dir <dir>` for isolated dry-run/staging directories, and `--json` for structured output):

```sh
# Preview exact Create/Update/Keep/Remove/SeedSkip/Conflict actions without mutating
mantle home plan modules/onix-home/brittonr.ncl
mantle home plan modules/onix-home/brittonr.ncl --json

# Inspect live drift across immutable, reactive, and seeded tiers plus user units
mantle home diff modules/onix-home/brittonr.ncl
mantle home diff modules/onix-home/brittonr.ncl --json

# Transactional apply: runs preflight_workflow, enforces fail-closed conflict checks,
# atomically swaps immutable/reactive files, skips existing seeded files, executes ONLY
# early-cutoff changed reload_hooks, and auto-rolls back if any step or hook fails
mantle home apply modules/onix-home/brittonr.ncl

# Apply with CAS generation fence (rejects concurrent writers), adopt legacy files, or skip preflight
mantle home apply modules/onix-home/brittonr.ncl --expect-generation 1 --json
mantle home apply modules/onix-home/brittonr.ncl --adopt --skip-preflight

# Inspect generations ledger and current live status
mantle home generations --json
mantle home status --json

# Atomic rollback to the previous generation (or an explicit target generation);
# fails closed on live local drift relative to the active generation unless `--adopt` is passed
mantle home rollback
mantle home rollback --to 1 --json
mantle home rollback --to 1 --adopt --json
```

### 2. Desktop Manifest & Lattice Verification Workflow

Run from the repository root:

```sh
# 1. Evaluate the Mantle-native desktop manifest and user home manifest (pure Nickel, zero Nix)
mantle eval modules/onix-desktop/onix-desktop.ncl --json
mantle eval modules/onix-home/brittonr.ncl --json

# 2. Project colocated desktop checks into a Lattice DAG
mantle workflow project-checks --file modules/onix-desktop/onix-desktop.ncl --json

# 3. Validate and strictly lint the Lattice verification workflow
mantle workflow check workflows/onix-desktop-verify.ncl --json

# 4. Run the parallel fail-closed Lattice verification DAG locally
mantle workflow run workflows/onix-desktop-verify.ncl --allow-local-effects
```

`workflows/onix-desktop-verify.ncl` runs seven parallel read-only arms (`eval-onix-desktop`, `eval-onix-cockpit`, `eval-design-tokens`, fail-closed Nushell `--ide-check` on `onix-menu.nu`, `onix-keys.nu`, and `onix-theme.nu`, and `project-desktop-checks`) joined at a `Merge(All)` verdict barrier.

### 3. Standalone Nickel & OnixOS Service Verification

When `nickel` is on `PATH` and OnixOS `lib/onix.ncl` is checked out at `$ONIXOS_LIB`:

```sh
# Typecheck and verify exact Nickel == Mantle evaluation parity
nickel typecheck modules/onix-desktop/onix-desktop.ncl
nickel typecheck modules/onix-home/brittonr.ncl
diff -u <(nickel export --format json modules/onix-home/brittonr.ncl | jq -S .) \
        <(mantle eval modules/onix-home/brittonr.ncl | jq -S .)

# Run the standalone OnixOS service + home-manifest zero-drift & negative contract test suite
nickel eval --import-path "$ONIXOS_LIB" <<< 'let onix = import "onix.ncl" in (import "onixos/tests-onix-desktop.ncl") onix'

# Lint the Lattice verification workflow directly
lattice import --check workflows/onix-desktop-verify.ncl
lattice lint --strict --json workflows/onix-desktop-verify.ncl
```

## Keybindings

Defined in `inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl` (summarized dynamically in `modules/onix-desktop/onix-desktop.ncl` and rendered directly into `.config/niri/onix-desktop-bindings.kdl` by `modules/onix-home/brittonr.ncl` and `onixos/services/onix-desktop.ncl`):

| Chord | Command | Action |
| --- | --- | --- |
| `Mod+Alt+Space` | `onix-menu` | Open the OnixOS Cockpit command palette |
| `Mod+Alt+Slash` | `onix-keys` | Open the searchable Niri keybinds cheatsheet |
| `Mod+Shift+T` | `onix-theme pick` | Open the interactive Onix theme pack picker |
| `Mod+Alt+T` | `onix-theme toggle-mode` | Toggle between the paired dark and light Onix theme packs |
