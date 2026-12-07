# Proposal: Ephemeral decision deck and flow-state shield

## Why

Decisions that need Britton arrive from four places: speculative fixes and Cairn sketches staged by agents, open Kiln decisions, FAIL/PASS gate announcements on the swarm, and `onix-doctor` health warnings. The fleet cockpit shows a count, and `onix-jump` can open the Kiln cockpit, but clearing the queue still means visiting each tool. Nothing records why a proposal was approved or rejected, so Mneme has no taste signal to learn from.

The cockpit also turns red for every non-critical alert, including during deep work, and there is no way to come back from focus with a summary of what queued up meanwhile.

## What Changes

- Add `onix-deck` (`Mod+D`; `Mod+T` is the theme toggle): a Python standard-library curses TUI and CLI that aggregates cards from the four sources concurrently under 2 s timeouts, supports `--list [--json]`, `--count [--json]`, `--since`, `--dry-run`, and approve/reject/override/snooze actions, and exits at inbox zero so its floating window vanishes. r[onix.deck.aggregate] r[onix.deck.tui] r[onix.deck.actions]
- Approve, reject and override append one event per decision to `~/.local/state/onix-mneme/taste-events.jsonl` and archive the card under `~/.local/state/onix-deck/archive/`. Approve commands run as argv lists, never through a shell. r[onix.deck.taste] r[onix.deck.approve_argv]
- Add `onix-flow` (`Mod+Shift+F` toggles): `on|off|toggle|status` over `~/.local/state/onix-flow/state.json`, Noctalia Do Not Disturb, an optional auto-off timer, and a three-bullet Return Brief written by the local model within 3 s or by a deterministic fallback. r[onix.flow.state] r[onix.flow.brief]
- Extend `fleet-cockpit-status` with `flow_shield`, `deck_count` and `critical`, and the `brittonr/fleet-cockpit` widget with a calm shield glyph while the shield is up and nothing is critical; left click opens the deck while cards wait. r[onix.flow.cockpit]

## Impact

- **Files**: `inventory/home-profiles/brittonr/noctalia/{deck.nix,deck/,cockpit.nix,cockpit/fleet-cockpit-status.sh,plugins.nix,plugins/fleet-cockpit/,lib/niri-keybinds.ncl,niri.nix}`.
- **Hosts**: every host with the `noctalia` Home Manager profile (the `hm-laptop` hosts and britton-desktop). No NixOS module or machine configuration changes.
- **Shared contracts**: the card directory, the flow state file and the taste-event journal are read and written by other tools; their schemas are fixed in the spec.
- **Risk**: The cockpit now runs `onix-deck --count` on every poll. Remote sources are cached (Kiln 15 s, swarm 60 s, onix-doctor 300 s), so a poll queries each remote source at most once per TTL. `onix-doctor` is slow when fleet peers are unreachable; its card source is bounded by the same 2 s timeout and reports a timeout instead.
- **Non-goals**: Mneme's taste distillation, the agents that stage speculative-fix and sketch cards, and Kiln's decision model.
- **Testing**: shellcheck, py_compile and flake8 on the new programs; fixture-driven smoke tests of `--list`, `--count`, actions, the TUI through a pty, and `onix-flow on/status/off/toggle` with a fake model endpoint, all in a temporary `XDG_STATE_HOME`; aspen3 toplevel evaluation, the validated Noctalia config, `niri-config-validate`, and `aspen3-input-palm-rejection`.

## Affected Specs

- `ephemeral-decision-deck`: deck aggregation, TUI, actions, taste journal, flow shield, Return Brief and cockpit integration.
