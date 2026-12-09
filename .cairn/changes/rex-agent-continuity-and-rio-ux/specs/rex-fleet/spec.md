# rex-fleet Specification

## Purpose

Scaffolded from explicit request material: Make Rex and coding agents resilient across deploys, reboots, and cross-host moves, and adapt Rio/Canario workspace UX: rex.service switch-to-configuration safety, agy and omp OSC 7577 Program Resume + resume.trust rules, rex-auto-resurrect --resume-programs, agy interrupted-turn recovery hook, rex-niri pour --migrate [--sync-git] [--close-source], Rio Plain-mode client + fleet regex Hints + OSC 133 prompt jumping, Canario host-colored Spaces + persistent Quake rex.scratch + live non-focus-stealing rex-fleet pane previews, and qwen38-p150x2 LimitCORE=0 + crash-loop/core-unit Prometheus alerts.

## Requirements

### Requirement: Deterministic core behavior
r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.core] The system MUST implement the requested behavior through deterministic, reviewable logic.

#### Scenario: Evaluate core behavior
r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.core.evaluate]
- GIVEN reviewed inputs for this change
- WHEN Cairn evaluates the core behavior
- THEN the result is stable for equivalent inputs
- AND hidden network, clock, or environment state is not required

### Requirement: Operator CLI surface
r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.cli] The system MUST expose the behavior through an operator-visible Cairn surface.

#### Scenario: Use operator surface
r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.cli.use]
- GIVEN an operator invokes the documented surface
- WHEN Cairn completes the command
- THEN the command emits a deterministic receipt
- AND the receipt includes stable issue information for invalid input

### Requirement: Verification coverage
r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.verification] The system MUST verify the change with positive and negative regression coverage.

#### Scenario: Run verification
r[cairn.developer_experience.rex_agent_continuity_and_rio_ux.verification.run]
- GIVEN the repository verification suite
- WHEN focused checks for `rex-fleet` run
- THEN valid fixtures pass
- AND invalid fixtures fail closed with deterministic issue codes
