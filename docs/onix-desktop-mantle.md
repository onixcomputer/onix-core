# OnixOS Desktop (Mantle-Native)

Operator runbook for the zero-Nix Nickel desktop manifest (`modules/onix-desktop/onix-desktop.ncl`) and typed Lattice verification workflow (`workflows/onix-desktop-verify.ncl`).

## Architecture

Desktop theme tokens, command palette actions, and Niri keybindings are defined once in pure Nickel (`.ncl`, zero Nix expressions) and consumed by two paths:

| Source-of-Truth Contract | Owns | NixOS Home Manager (today) | Mantle Zero-Nix Path |
| --- | --- | --- | --- |
| `inventory/home-profiles/brittonr/base/design-tokens.ncl` | Theme packs, WCAG 2.1 contrast contracts, ANSI16, wallpaper tokens | `design-tokens.nix` evaluates via `lib/wasm.nix` and builds per-pack bundles; `onix-theme.nix` packages `onix-theme` | Imported directly by `modules/onix-desktop/onix-desktop.ncl` (`themes.*`) |
| `inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl` | Cockpit categories, actions, capability probes, execution modes | `cockpit.nix` writes `cockpit-manifest.json` and packages `onix-menu` (`writeNuBin`) | Imported directly by `modules/onix-desktop/onix-desktop.ncl` (`cockpit.*`) |
| `inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl` | Niri action, spawn, and raw binding groups | `lib/niri-keybinds.nix` renders Niri KDL and `niri-keybinds.json` for `onix-keys` (`writeNuBin`) | Imported directly by `modules/onix-desktop/onix-desktop.ncl` (`keybinds.*`) |
| `modules/onix-desktop/onix-desktop.ncl` | Unified `onix.desktop.mantle.v1` manifest (`meta`, `themes`, `cockpit`, `keybinds`, `packages`, `checks`) | Not required by Nix eval | Direct Mantle entrypoint (`mantle eval`, `mantle workflow project-checks`) |

### Graduation Status (Honest Scope)

- **Live today on NixOS:** Home Manager evaluates the three `.ncl` sources and installs Niri, Noctalia, Rio, Fuzzel, `onix-menu`, `onix-keys`, and `onix-theme`.
- **Live today under Mantle (zero Nix):** `modules/onix-desktop/onix-desktop.ncl` dynamically imports all three contracts, declares the base and host-profile package sets (`aspen3`, `britton-desktop`), declares colocated `checks` for `mantle workflow project-checks`, and is gated by `workflows/onix-desktop-verify.ncl`.
- **Remaining graduation step:** Replacing the thin Home Manager XDG file/service wiring with Mantle user-profile activation uses the exact same `.ncl` contracts and pure-Nushell binaries (`onix-menu.nu`, `onix-keys.nu`, `onix-theme.nu`) without duplicating palettes, menus, or keybinds.

## Operator Commands

Run from the repository root:

```sh
# 1. Evaluate the Mantle-native desktop manifest (pure Nickel, zero Nix)
mantle eval modules/onix-desktop/onix-desktop.ncl

# Emit machine-readable JSON
mantle eval modules/onix-desktop/onix-desktop.ncl --json

# 2. Project colocated desktop checks into a Lattice DAG
mantle workflow project-checks --file modules/onix-desktop/onix-desktop.ncl

# Emit the canonical mantle.workflow-project.v1 JSON envelope
mantle workflow project-checks --file modules/onix-desktop/onix-desktop.ncl --json

# 3. Validate and strictly lint the Lattice verification workflow
mantle workflow check workflows/onix-desktop-verify.ncl

# 4. Run the parallel fail-closed Lattice verification DAG locally
mantle workflow run workflows/onix-desktop-verify.ncl --allow-local-effects
```

`workflows/onix-desktop-verify.ncl` runs seven parallel read-only arms (`eval-onix-desktop`, `eval-onix-cockpit`, `eval-design-tokens`, fail-closed Nushell `--ide-check` on `onix-menu.nu`, `onix-keys.nu`, and `onix-theme.nu`, and `project-desktop-checks`) joined at a `Merge(All)` verdict barrier.

For standalone Nickel verification when `nickel` is on `PATH`:

```sh
nickel typecheck modules/onix-desktop/onix-desktop.ncl
nickel export --format json modules/onix-desktop/onix-desktop.ncl
lattice import --check workflows/onix-desktop-verify.ncl
lattice lint --strict --json workflows/onix-desktop-verify.ncl
```

## Keybindings

Defined in `inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl` (and summarized dynamically under `keybinds.cockpit_chords` and `keybinds.theme_chords` in `modules/onix-desktop/onix-desktop.ncl`):

| Chord | Command | Action |
| --- | --- | --- |
| `Mod+Alt+Space` | `onix-menu` | Open the OnixOS Cockpit command palette |
| `Mod+Alt+Slash` | `onix-keys` | Open the searchable Niri keybinds cheatsheet |
| `Mod+Shift+T` | `onix-theme pick` | Open the interactive Onix theme pack picker |
| `Mod+Alt+T` | `onix-theme toggle-mode` | Toggle between the paired dark and light Onix theme packs |
