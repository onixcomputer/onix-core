# Tasks: Ephemeral decision deck and flow-state shield

- [x] [serial] Implement `onix-deck` (`deck/onix-deck.py`): four concurrent bounded sources with per-source cache, card schema validation, `--list/--count [--json] [--since]`, `--spawn`, approve/reject/override/snooze, `--dry-run`, and the curses TUI that exits at inbox zero r[onix.deck.aggregate] r[onix.deck.tui] r[onix.deck.actions] r[onix.deck.approve_argv]
- [x] [serial] Append taste events to `onix-mneme/taste-events.jsonl` and archive resolved cards r[onix.deck.taste]
- [x] [parallel] Implement `onix-flow` (`deck/onix-flow.sh`): `on|off|toggle|status`, DND save/restore, auto-off timer, model Return Brief with deterministic fallback r[onix.flow.state] r[onix.flow.brief]
- [x] [serial] Package both in `deck.nix`, bind `Mod+D` and `Mod+Shift+F` in `lib/niri-keybinds.ncl`, and float the `onix-deck` window in `niri.nix` r[onix.deck.tui] r[onix.flow.state]
- [x] [serial] Add `flow_shield`, `deck_count` and `critical` to `fleet-cockpit-status`, the shield rendering and deck click to the `brittonr/fleet-cockpit` widget, and the `deckCommand` setting r[onix.flow.cockpit]
- [x] [serial] Verify shellcheck, py_compile and flake8; smoke-test deck listing, actions, TUI and flow shield in a temporary `XDG_STATE_HOME` r[onix.deck.aggregate.list] r[onix.deck.aggregate.timeout] r[onix.deck.tui.inbox_zero] r[onix.deck.actions.dry_run] r[onix.deck.approve_argv.confirm] r[onix.deck.taste.reject] r[onix.flow.state.expiry] r[onix.flow.brief.offline] r[onix.flow.cockpit.critical]
- [x] [serial] Verify aspen3 toplevel evaluation, the validated Noctalia config, `niri-config-validate` and `aspen3-input-palm-rejection` r[onix.flow.cockpit]
