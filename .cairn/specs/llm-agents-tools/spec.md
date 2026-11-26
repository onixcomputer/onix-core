# Llm Agents Tools Specification

## Purpose

Defines the `llm-agents-tools` capability.

## Requirements

### Requirement: The selected workstations install omp

r[onix.llm_agents.omp.scope] `britton-desktop` and `aspen3` MUST install the
`omp` agent package from the pinned `llm-agents` flake input. Every other
machine tagged `llm-client` MUST keep its current agent set.

#### Scenario: Selected machines install the agent

r[onix.llm_agents.omp.scope.selected]
- GIVEN the evaluated `environment.systemPackages` of the selected machines
- WHEN package names are rendered
- THEN `omp` MUST be present on `britton-desktop`
- AND `omp` MUST be present on `aspen3`

#### Scenario: Unselected llm-client machines stay unchanged

r[onix.llm_agents.omp.scope.unselected]
- GIVEN an `llm-client` machine outside the selection
- WHEN its evaluated package names are rendered
- THEN `omp` MUST be absent

### Requirement: The agent comes from the pinned input

r[onix.llm_agents.omp.source] The agent MUST come from the pinned
`llm-agents` flake input through the existing `llm-agents` Clan module. The
change MUST NOT add a flake input, a lock node, or an out-of-band version
pin.

#### Scenario: No second source is introduced

r[onix.llm_agents.omp.source.single]
- GIVEN the modified service inventory and the flake input list
- WHEN the agent package is resolved for the selected machines
- THEN it MUST be the `omp` package of the pinned `llm-agents` input
- AND the flake input list MUST be unchanged

### Requirement: The addition has positive and negative verification

r[onix.llm_agents.omp.verification] The repository MUST verify the scope
with both positive and negative checks, and the packaged agent MUST pass its
own smoke test.

#### Scenario: The focused scope check accepts and rejects

r[onix.llm_agents.omp.verification.focused]
- GIVEN the evaluated package lists of two selected machines and one
  unselected `llm-client` machine
- WHEN the focused check runs
- THEN it MUST accept `omp` on both selected machines
- AND it MUST reject a bogus agent name on those machines
- AND it MUST reject `omp` on the unselected machine

#### Scenario: The configured package runs

r[onix.llm_agents.omp.verification.smoke]
- GIVEN the agent package entry taken from a selected machine's evaluated
  package list
- WHEN that package is built and its smoke test runs
- THEN the smoke test MUST succeed

### Requirement: The agent uses its supported compiler and runtime pairing

r[onix.llm_agents.bun_compiler] The `omp` package MUST use the supported
compiler and runtime pairing selected by the pinned `llm-agents` package.
An older repository Bun pin MUST NOT override the compiler required by that
package. The bun2nix build hook MUST use the matching compiler, and the built
agent MUST pass its own smoke test.

#### Scenario: An upstream upgrade requires a newer Bun

r[onix.llm_agents.bun_compiler.pinned]
- GIVEN the pinned llm-agents `omp` package requires Bun >=1.4
- AND the repository retains an older Bun pin for other consumers
- WHEN the agent is built
- THEN the compile MUST use the upstream package's supported Bun
- AND the build hook MUST use that same bun
- AND the built agent MUST pass its own smoke test

### Requirement: The selected machines run an agent-equipped system

r[onix.llm_agents.omp.deployment] Both selected machines MUST be deployed to
a system whose package list contains the agent, and the agent executable
MUST resolve on the target.

#### Scenario: The deployed path contains the agent

r[onix.llm_agents.omp.deployment.path]
- GIVEN the deployed system on `britton-desktop` and `aspen3`
- WHEN the agent executable is resolved on each target
- THEN each host MUST report the packaged executable

### Requirement: Aspen3 installs Grok Bot

r[onix.llm_agents.grok_bot.scope] `aspen3` MUST install the `grok-bot`
package through the shared `llm-agents` Clan instance and MUST keep its
existing agent packages. No other machine tagged `llm-client` MUST install
it.

#### Scenario: Aspen3 installs the app

r[onix.llm_agents.grok_bot.scope.aspen3]
- GIVEN the evaluated `aspen3` NixOS configuration
- WHEN its `environment.systemPackages` names are rendered
- THEN `grok-bot` MUST be present
- AND `pi`, `openspec`, `hermes-agent`, `omp` and `qwen-code` MUST remain
  present

#### Scenario: Other llm-client machines stay unchanged

r[onix.llm_agents.grok_bot.scope.unselected]
- GIVEN the evaluated configuration of every other `llm-client` machine
- WHEN its `environment.systemPackages` names are rendered
- THEN `grok-bot` MUST be absent

### Requirement: Grok Bot comes from the pinned input

r[onix.llm_agents.grok_bot.source] The installed package MUST be the
`grok-bot` package of the pinned `llm-agents` flake input. The change MUST
NOT add a flake input, a lock node, an overlay or an `allowUnfree`
exception.

#### Scenario: No second source is introduced

r[onix.llm_agents.grok_bot.source.single]
- GIVEN the `grok-bot` entry of Aspen3's evaluated package list
- WHEN its output path is compared with
  `inputs.llm-agents.packages.x86_64-linux.grok-bot`
- THEN both paths MUST be identical
- AND the change MUST leave `flake.nix` and `flake.lock` untouched

### Requirement: The installed app starts

r[onix.llm_agents.grok_bot.launch] The installed package MUST provide the
`grok-bot` launcher, a desktop entry that claims the `grokbot://` sign-in
URL scheme, and its icon, and the launcher MUST start the application in a
graphical session.

#### Scenario: The launcher starts under a display server

r[onix.llm_agents.grok_bot.launch.display]
- GIVEN the package built from Aspen3's evaluated package list
- WHEN `grok-bot` starts under a display server with an isolated home
- THEN its main process MUST keep running until it is stopped
- AND it MUST NOT exit on a missing library or a sandbox failure

### Requirement: Aspen3 installs both Google Antigravity packages

r[onix.llm_agents.antigravity.scope] Aspen3 MUST install `antigravity-cli` and `antigravity-hub` through the existing `llm-agents` Clan instance, retain its existing agent packages, and leave every other machine's package selection unchanged.

#### Scenario: Scoped additive package selection

r[onix.llm_agents.antigravity.scope.selected]
- GIVEN the evaluated NixOS package lists
- WHEN the Antigravity additions are selected
- THEN Aspen3 MUST contain both packages alongside `grok-bot`, `pi`, `openspec`, `hermes-agent`, `omp`, and `qwen-code`
- AND every other NixOS machine MUST exclude both additions

### Requirement: Both packages come from the existing pinned input

r[onix.llm_agents.antigravity.source] Both selected package outputs MUST match `inputs.llm-agents.packages.x86_64-linux`, without adding an input, changing the lock, or introducing an overlay or licensing exception.

#### Scenario: Existing package provider is reused

r[onix.llm_agents.antigravity.source.pinned]
- GIVEN Aspen3's evaluated Antigravity package entries
- WHEN their output paths are compared with the pinned llm-agents input
- THEN each path MUST match its corresponding input package

### Requirement: The packages expose their upstream launchers

r[onix.llm_agents.antigravity.launchers] The selected CLI MUST provide a working `agy --help` command, and the selected app MUST provide the `antigravity` launcher, desktop entry, and icon with its `antigravity://` handler.

#### Scenario: Built packages provide the user entry points

r[onix.llm_agents.antigravity.launchers.built]
- GIVEN the packages built from Aspen3's evaluated configuration
- WHEN the CLI help runs and the app's installed launchers and desktop assets are inspected
- THEN the help command MUST succeed
- AND the app launcher, desktop entry, icon, and URL handler MUST be present
