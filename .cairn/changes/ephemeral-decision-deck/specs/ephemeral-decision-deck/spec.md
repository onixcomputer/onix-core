# Ephemeral Decision Deck and Flow Shield

## ADDED Requirements

### Requirement: Card aggregation

r[onix.deck.aggregate] `onix-deck` MUST collect pending cards concurrently from staged card files in `$XDG_STATE_HOME/onix-deck/cards/*.json`, open Kiln decisions (`kiln-fleet decisions`), FAIL/PASS/gate announcements (`swarm-news read bots.announce --last 15`), and `onix-doctor --json` warnings and failures. Each remote source MUST be bounded by a timeout of at most 2 s by default and MUST degrade on its own when it times out, fails or is not installed. Cards MUST follow the shared card schema (`schema_version` 1, `id`, `kind` in `speculative-fix|kiln-decision|swarm-gate|sketch-cairn|health-alert|taste-rule`, `title`, `summary`, `severity` in `info|warn|critical`, `project`, RFC 3339 `created_at`, `proof_status` in `verified|pending|failed|none`, optional `diff_path`, `diff_sha256`, `worktree_path`, `actions.approve_cmd` as an argv list, `actions.jump_target`). Local card files MUST NOT use `kind: "kiln-decision"` (reserved for the live Kiln source), and `kiln-decision` cards MUST NOT carry `approve_cmd`. When any source fails (`sources.*.ok == false`), `onix-deck` MUST NOT report "inbox zero" and MUST surface the source error count. Archived and snoozed cards MUST NOT be pending.

#### Scenario: Fixture cards listed

r[onix.deck.aggregate.list]
- GIVEN valid card files and one file with an unsupported `schema_version` in a temporary `XDG_STATE_HOME`
- WHEN `onix-deck --list --json` runs
- THEN it MUST print every valid card ordered by severity and report the invalid file as a degraded `local` source
- AND `onix-deck --count` MUST print the number of those cards

#### Scenario: Slow source

r[onix.deck.aggregate.timeout]
- GIVEN a source command that does not answer within the timeout
- WHEN `onix-deck --list` runs
- THEN it MUST still list the other sources' cards and report that source as timed out

### Requirement: Ephemeral keyboard-first TUI

r[onix.deck.tui] Run in a terminal, `onix-deck` MUST offer `j`/`k` and arrow navigation, `a` approve, `r` reject with a typed or Earwig voice note, `o` override, `d` diff inspection, Enter to jump to the card's target, `s` to snooze for 60 minutes, and `q` to quit, and MUST exit as soon as no card remains. `onix-deck --spawn`, bound to `Mod+D`, MUST open the TUI in a new terminal window only when cards are pending.

#### Scenario: Inbox zero closes the deck

r[onix.deck.tui.inbox_zero]
- GIVEN the deck holds three cards
- WHEN the user snoozes one, approves one and rejects one
- THEN the TUI MUST exit with status 0

### Requirement: Safe resolution

r[onix.deck.actions] Approving a `kiln-decision` card MUST answer it with `kiln-fleet answer`; rejecting or overriding it MUST answer with the note. Snoozes MUST persist in `$XDG_STATE_HOME/onix-deck/snoozed.json` until they expire. A resolved card MUST be archived under `$XDG_STATE_HOME/onix-deck/archive/` and its staged file removed. With `--dry-run`, no command, answer, journal entry, archive or snooze MUST be written.

#### Scenario: Dry run

r[onix.deck.actions.dry_run]
- GIVEN a card with an `approve_cmd`
- WHEN `onix-deck --approve ID --dry-run` runs
- THEN it MUST print the command it would run and change no file

r[onix.deck.approve_argv] An `approve_cmd` MUST run as an argv list without a shell, only after explicit confirmation displaying the full untruncated argv, working directory and any `diff_path`/`diff_sha256` identity (`y` in the TUI, `--yes` on the command line), and in `worktree_path` when that directory exists. A `diff_path` that is not a regular file or does not match a pinned `diff_sha256` MUST block execution, and a non-zero exit MUST keep the card pending.

#### Scenario: Approve without confirmation

r[onix.deck.approve_argv.confirm]
- GIVEN a card with an `approve_cmd`
- WHEN `onix-deck --approve ID` runs without `--yes`
- THEN it MUST refuse with exit status 2 and run nothing

### Requirement: Taste journal

r[onix.deck.taste] Every successful approve, reject or override MUST append exactly one line `{"schema_version":1,"ts","action","card_id","project","kind","note","diff_summary"}` to `$XDG_STATE_HOME/onix-mneme/taste-events.jsonl`, where `diff_summary` counts the files and added/removed lines of `diff_path` when it exists.

#### Scenario: Rejection recorded

r[onix.deck.taste.reject]
- GIVEN a pending card
- WHEN it is rejected with the note `too risky`
- THEN the journal MUST gain one `reject` event with that note and the card MUST be archived

### Requirement: Flow shield state

r[onix.flow.state] `onix-flow on [--minutes N] [--reason manual|focus]` MUST arm the expiry timer before changing DND or committing state for timed shields (aborting cleanly if timer arming fails), turn on Noctalia Do Not Disturb only when it was off (preserving preexisting user-enabled DND), write `{"schema_version":1,"active":true,"since","until","reason"}` to `$XDG_STATE_HOME/onix-flow/state.json`, and refresh the cockpit widget. `onix-flow off` MUST set `active` to false and restore Do Not Disturb only if the shield turned it on, retaining the restoration marker until IPC acknowledges restoration. Every invocation (`on`, `off`, `toggle`, `status`) MUST reconcile expired shields and any pending DND restoration marker. `onix-flow toggle`, bound to `Mod+Shift+F`, MUST switch between them, and `onix-flow status [--json]` MUST report the state and the queued card count. A shield whose `until` has passed MUST read as off.

#### Scenario: Timed shield expires

r[onix.flow.state.expiry]
- GIVEN a shield started with `--minutes 30` whose `until` has passed
- WHEN `onix-flow status` or `fleet-cockpit-status` runs
- THEN it MUST report the shield as off

### Requirement: Return Brief

r[onix.flow.brief] When the shield drops, `onix-flow off` MUST produce exactly three bullets summarizing the cards created since `since`. It MUST ask the local chat completions endpoint with a 3 s limit when cards arrived, MUST accept the reply only if it yields three bullets, and MUST otherwise fall back to a deterministic local summary. The brief MUST be printed, saved to `$XDG_STATE_HOME/onix-flow/last-brief.md`, and sent as a notification.

#### Scenario: Model offline

r[onix.flow.brief.offline]
- GIVEN the model endpoint refuses connections
- WHEN `onix-flow off` runs
- THEN it MUST print three deterministic bullets and exit 0

### Requirement: Calm cockpit while shielded

r[onix.flow.cockpit] `fleet-cockpit-status --json` MUST include `flow_shield` (`active`, `since`, `until`), `deck_count` (null when `onix-deck` is unavailable) and `critical`. While the shield is active and nothing is critical (no failed system unit and no critical card), its `level` MUST be `shielded` and the `brittonr/fleet-cockpit` widget MUST show the shield glyph without an alert count or error color, keeping the alerts and queued count in its tooltip. Left click MUST open `onix-deck --spawn` while `deck_count` is above zero and `onix-jump` otherwise. The generated Noctalia config MUST still pass `noctalia config validate`.

#### Scenario: Critical alert breaks through

r[onix.flow.cockpit.critical]
- GIVEN the shield is active and the deck holds a critical card
- WHEN `fleet-cockpit-status --json` runs
- THEN `critical` MUST be true and `level` MUST be `attention`
