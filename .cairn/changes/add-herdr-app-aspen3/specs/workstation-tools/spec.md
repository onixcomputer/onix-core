# Workstation Tools Specification Delta

## ADDED Requirements

### Requirement: aspen3 installs the Herdr desktop app

r[onix.aspen3.herdr_app.install] `aspen3` MUST install `herdr-app` in
`brittonr`'s Home Manager packages. No other machine MUST gain it, and
every existing `aspen3` package entry MUST remain present.

#### Scenario: aspen3 installs the app

r[onix.aspen3.herdr_app.install.aspen3]
- GIVEN the evaluated `home-manager.users.brittonr.home.packages` of `aspen3`
- WHEN package names are rendered
- THEN `herdr-app` MUST be present

#### Scenario: other machines do not install the app

r[onix.aspen3.herdr_app.install.scope_negative]
- GIVEN the evaluated `home-manager.users.brittonr.home.packages` of
  `britton-desktop`
- WHEN package names are rendered
- THEN `herdr-app` MUST NOT be present
- AND a bogus `herdr-app-bogus` name MUST NOT be present on `aspen3`

### Requirement: herdr-app comes from the pinned llm-agents input

r[onix.aspen3.herdr_app.source] The package MUST resolve from
`inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-app`
at the revision locked in `flake.lock`. The change MUST NOT add a flake
input, a lock node, or a package definition in onix-core or onixpkgs.

#### Scenario: The pinned input supplies the package

r[onix.aspen3.herdr_app.source.llm_agents]
- GIVEN the locked `llm-agents` revision
- WHEN `aspen3` resolves the app package
- THEN the derivation MUST come from that revision's `packages` output
- AND the flake input list and `flake.lock` MUST be unchanged

### Requirement: The app resolves a packaged herdr-core

r[onix.aspen3.herdr_app.core] The installed app MUST find a `herdr-core`
through its own PATH that answers `--version` with `hc <version>` at or
above the app's minimum core version, so it never needs the upstream
network installer.

#### Scenario: The wrapper supplies a compatible core

r[onix.aspen3.herdr_app.core.wrapper]
- GIVEN the installed `herdr-app` wrapper on `aspen3`
- WHEN the wrapper's PATH and the core it names are inspected
- THEN the wrapper MUST name a packaged `herdr-core`
- AND that binary MUST answer `--version` as `hc`
- AND the app MUST ship its desktop entry

### Requirement: The desktop app stays separate from the wrapped Herdr

r[onix.aspen3.herdr_app.scope] The wrapped fleet `herdr` package, its
static plugin registry, the generated desktop Herdr config, and the
`herdr-iroh` service MUST remain unchanged, because `herdr-app` is a
separate Herdr generation with its own `~/.config/herdr-app` state.

#### Scenario: Fleet Herdr stays untouched

r[onix.aspen3.herdr_app.scope.fleet]
- GIVEN the evaluated `aspen3` system packages and Home Manager Herdr profile
- WHEN the app installation lands
- THEN the wrapped `herdr` package and the `herdr-iroh` package list MUST
  be unchanged accumulate-wise
- AND no fleet Herdr plugin or socket configuration MUST be claimed for the
  desktop app

### Requirement: The addition is verified

r[onix.aspen3.herdr_app.verification] The change MUST include focused
positive and negative checks for the installation, its scope, and its
core discovery.

#### Scenario: The focused check builds

r[onix.aspen3.herdr_app.verification.check]
- GIVEN the `aspen3-herdr-app` check
- WHEN it is built for `x86_64-linux`
- THEN it MUST pass its install, scope, and core assertions

### Requirement: The opencode fixed-output pin is repinned

r[onix.opencode.node_modules.hash] The system closure MUST build with
nixpkgs' `opencode` 2.2.5 `node_modules` fixed-output derivation repinned to
the hash our builders reproducibly produce, because the pinned revision's
recorded hash fails every build.

#### Scenario: The closure builds past opencode

r[onix.opencode.node_modules.hash.build]
- GIVEN `nixpkgs-penpot` rev `6dadaf4375be` and its `opencode` 2.2.5
- WHEN a machine closure containing `pkgs.opencode` is built
- THEN the `node_modules` fixed-output check MUST pass
- AND the installed `opencode` MUST remain 2.2.5, not a downgrade

### Requirement: aspen3 runs the Herdr desktop app

r[onix.aspen3.herdr_app.deploy] `aspen3` MUST run a system whose
`brittonr` profile resolves `herdr-app`, and the app MUST start on the
running Niri session and present its window.

#### Scenario: The deployed host presents the app

r[onix.aspen3.herdr_app.deploy.window]
- GIVEN the activated `aspen3` system
- WHEN `herdr-app` is started in brittonr's Niri session
- THEN the process MUST keep running
- AND Niri MUST list its window with app ID `herdr-app`
