# Llm Agents Tools Delta

## MODIFIED Requirements

### Requirement: The selected workstations install omp

r[onix.llm_agents.omp.scope] `britton-desktop`, `aspen3`, and `britton-air`
MUST install the `omp` agent package from the pinned `llm-agents` flake input.
Every other machine tagged `llm-client` MUST keep its current agent set.

#### Scenario: Selected machines install the agent

r[onix.llm_agents.omp.scope.selected]
- GIVEN the evaluated package lists of the selected machines
- WHEN package names are rendered
- THEN `omp` MUST be present on `britton-desktop`
- AND `omp` MUST be present on `aspen3`
- AND `omp` MUST be present in `britton-air`'s Home Manager packages

## ADDED Requirements

### Requirement: OMP exposes Underclass Claude models

r[onix.underclass.claude.omp] The Underclass OMP provider MUST include catalog
rows whose `owned_by` is `underclass-claude`, using the Anthropic Messages API
and the catalog's context and output limits.

#### Scenario: Claude rows are discovered

- **GIVEN** a reachable Underclass pool whose `/v1/models` lists `underclass-claude`
- **WHEN** OMP refreshes the `underclass` provider
- **THEN** `omp models underclass` MUST list `claude-fable-5-2`,
  `claude-opus-5-5`, and `claude-sonnet-5-5`
- **AND** a one-shot prompt using each of those models MUST return assistant text.

### Requirement: Claude requests carry the Claude Code fingerprint

r[onix.underclass.claude.request] Underclass-Claude requests MUST carry
`x-app: cli`, a `claude-cli/2.1.290` user agent, the
`claude-code-20250219` beta, and a system text block starting with
`You are Claude Code, Anthropic's official CLI for Claude.`.

#### Scenario: The latest model version gate is satisfied

- **GIVEN** Underclass forwards the request to Anthropic's subscription surface
- **WHEN** OMP requests `claude-fable-5-2` or `claude-opus-5-5`
- **THEN** the request MUST NOT be rejected as `claude_code_version_too_old`
- **AND** the response MUST be visible to OMP as assistant text.

### Requirement: britton-air shares the desktop pool

r[onix.underclass.claude.remote] `britton-air` MUST read
`britton-desktop`'s Underclass proxy key over SSH and MUST forward
`127.0.0.1:8080` to the desktop through a persistent per-user SSH tunnel.

#### Scenario: The tunnel and provider are active

- **GIVEN** `launchd.agents.underclass-ssh-tunnel` is loaded for brittonr
- **WHEN** OMP starts on britton-air
- **THEN** model discovery MUST list the desktop pool's Claude models
- **AND** a prompt using `underclass/claude-fable-5-2` MUST return text
- **AND** no subscription credential file MUST be copied to britton-air.

### Requirement: Mesh-LLM keeps serving

r[onix.mesh_llm.private_inference.health] The private Mesh-LLM sidecar MUST
remain active on `britton-desktop` and `aspen3` and MUST answer chat
completions for its existing local and OpenCode Go models.

#### Scenario: A mesh completion succeeds

- **GIVEN** the private inference mesh is running
- **WHEN** a chat completion is sent to its loopback API
- **THEN** both the native local model and an `opencode-go/` model MUST return
  a completion.
