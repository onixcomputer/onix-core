## Why

`aspen3` is brittonr's interactive Niri desktop. It already runs the wrapped
Herdr terminal multiplexer (`pkgs.herdr`, built from the pinned
`llm-agents-herdr` input) with the fleet plugin registry and the
`herdr-iroh` remote access module. The pinned `llm-agents` input additionally
packages **herdr-app**, the Herdr desktop app (GPUI, `herdrdev/herdr-app`
v0.1.11), and its **herdr-core** dependency (v0.1.18), which `aspen3` does
not have.

## What Changes

- Install `inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-app`
  in `brittonr`'s Home Manager packages on `aspen3` only.
- Keep the existing machine package entries, the wrapped `herdr` package,
  and the `herdr-iroh` module untouched. `herdr-app` is a separate Herdr
  generation: it keeps its own `~/.config/herdr-app` state and drives the
  `herdr-core` that the packaged wrapper puts on its PATH, so it does not
  load the fleet plugin registry or replace the wrapped multiplexer.
- Add focused positive and negative checks in `_home-manager-checks.nix`
  that prove the package is installed on `aspen3`, absent on
  `britton-desktop`, ships its desktop entry, and resolves a `herdr-core`
  that answers as `hc`.

## Impact

- **Files**: `machines/aspen3/configuration.nix`,
  `flake-outputs/_home-manager-checks.nix`, `.cairn/changes/add-herdr-app-aspen3/*`.
- **Risk**: The package builds GPUI plus vendored Ghostty from source; it
  adds a second Herdr generation to the host, so fleet Herdr plugin/config
  state does not appear in the desktop app. No new flake input, lock node,
  service, secret, or package definition in onix-core or onixpkgs.
- **Non-goals**: No change to the wrapped `herdr` package, its static plugin
  registry, the `herdr-iroh` allowlist, or any other machine. No Home
  Manager profile or config generation for the app.
- **Testing**: Build `herdr-app` from the repo's locked `llm-agents`
  revision against the repo nixpkgs, run `herdr-app --version` and
  `herdr-core --version`, evaluate the `aspen3` and `britton-desktop`
  package lists, build the new `aspen3-herdr-app` check, then run the Cairn
  gates and `cairn validate`.

## Affected Specs

- `workstation-tools`: Herdr desktop app installation, source, core
  discovery, and separation from the wrapped Herdr.
