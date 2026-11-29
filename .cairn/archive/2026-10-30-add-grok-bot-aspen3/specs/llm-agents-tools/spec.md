## ADDED Requirements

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
