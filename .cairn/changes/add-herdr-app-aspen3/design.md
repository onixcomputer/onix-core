## Context

`aspen3` installs the wrapped `herdr` (terminal multiplexer) from
`pkgs.herdr`, whose base is `inputs.llm-agents-herdr.packages.herdr` and
whose static plugin registry only applies to Herdr 0.9.3. The main
`llm-agents` input at the locked revision `baf924369` packages three
related but separate programs:

- `herdr` 0.9.5 — the terminal workspace manager already provided by the
  wrapped fleet package.
- `herdr-app` 0.1.11 — the Herdr desktop app (`herdrdev/herdr-app`), a GPUI
  window that displays terminals and agents.
- `herdr-core` 0.1.18 — the process that runs those terminals.

The app carries no core of its own (`src/core_bin.rs`): it looks for a
`herdr-core`/`hc` binary in `settings.json`, its PATH, the login shell's
PATH, then the usual install dirs, and only accepts a candidate whose
`--version` starts with `hc `. Without one it offers a network installer.
The `herdr-app` package wrapper appends `herdr-core` 0.1.18 to the app's
PATH, and the app's `distribution/core-version` (0.1.11) accepts that core
(observed `hc 0.1.18`, captured by running both binaries).

`herdr-app` is not the same generation as the wrapped `herdr` 0.9.3: it
keeps state under `~/.config/herdr-app` and drives its own core, so it does
not see the fleet plugin registry, the generated `~/.config/herdr/config.toml`,
or the `herdr-iroh` socket.

## Decisions

### Decision: Take the package from the pinned `llm-agents` input

**Choice:** Install
`inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-app`
directly in `aspen3`'s Home Manager package list.

**Rationale:** The package is already in the flake input the repo pins for
agent tooling, so no onixpkgs package, no new flake input, and no lock
change is needed. onixpkgs wraps `herdr` 0.9.3 only, and `herdr-app` bakes
in no onix-core data. This matches how the repo already reads
`inputs.llm-agents.packages` elsewhere.

### Decision: Install through Home Manager, not system packages

**Choice:** Add `herdrAppPackage` to `home-manager.users.brittonr.home.packages`
in `machines/aspen3/configuration.nix`.

**Rationale:** `aspen3` is single-user, and its Home Manager package list is
where its per-user desktop applications live (`agentaps`, `rnote`,
`xournalpp`). The app writes `~/.config/herdr-app` state for brittonr.

### Decision: Leave the wrapped fleet Herdr untouched

**Choice:** Do not change `pkgs.herdr`, the `herdr-iroh` module, or the
desktop Home Manager Herdr profile.

**Rationale:** Those are the fleet multiplexer's contract: the static
plugin registry, the generated `config.toml`, and the mode-0600 Iroh
socket belong to the wrapped 0.9.3 package. The desktop app speaks the
1.x core API generation and would not consume them; wiring it in would
claim a compatibility the packages do not have.

### Decision: Prove installation, scope, and core discovery with checks

**Choice:** Add `aspen3-herdr-app` to `_home-manager-checks.nix` with
assertions for presence on `aspen3`, absence on `britton-desktop`, a bogus
package negative, and a build-time check that the wrapper puts a
`herdr-core` on the app's PATH, that it answers as `hc`, and that the
desktop entry is installed.

**Rationale:** Repo convention requires positive and negative coverage for
machine-scoped package additions. Building the app against the repo's
locked revision and nixpkgs already proved the derivation resolves; the
check keeps the install, its scope, and the core dependency from drifting.

## Risks / Trade-offs

- Two Herdr generations on one host. Control: the spec states the
  separation explicitly; the desktop app deliberately ignores fleet
  plugin/config state.
- The app can self-update unless `HERDR_APP_RELEASE` is absent at build
  time. Control: the packaged derivation sets neither, so neither the app
  update path nor a telemetry endpoint is compiled in.
- A user-installed `herdr-core` earlier on PATH wins over the packaged one
  (`--suffix PATH`). Control: the check fails if the wrapper carries no
  core; an older host-installed core would show up as a core mismatch in
  the app rather than silently changing it.

## Non-Claims

This change does not integrate the desktop app with the fleet plugin
registry, the generated Herdr config, or `herdr-iroh`, and it does not
deploy or launch the app on `aspen3`.
