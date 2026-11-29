## ADDED Requirements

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
