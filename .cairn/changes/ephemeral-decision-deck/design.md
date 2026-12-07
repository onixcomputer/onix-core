# Design: Ephemeral decision deck and flow-state shield

## Context

The Noctalia profile already ships the `brittonr/fleet-cockpit` bar widget, its bounded `fleet-cockpit-status` helper, `onix-jump` and `onix-voice-capture` (`cockpit.nix`). Home Manager imports every `.nix` file in the profile directory, so a new `deck.nix` is picked up without an import list. Kiln exposes decisions through `kiln-fleet decisions` (`{"decisions": [{identity, question, raised_ms, answer, closed_ms, …}]}`) and answers through `kiln-fleet answer --decision ID --text TEXT`. `swarm-news read GROUP --last N` prints a JSON array of articles. `onix-doctor --json` prints `{host, status, checks: [{name, status, detail}]}` and exits 1 or 2 on warnings or failures. Noctalia's IPC offers `notification-dnd-status` (`on`/`off`) and `notification-dnd-set on|off`, and plugin events through `noctalia msg plugin <entry> all refresh`.

## Decisions

### 1. Shared file contracts

**Choice:** Three files form the interface with other tools, all under `$XDG_STATE_HOME` (default `~/.local/state`):

- `onix-deck/cards/*.json`: one card per file, `{"schema_version":1,"id","kind","title","summary":[…],"severity","project","created_at","proof_status","diff_path","worktree_path","actions":{"approve_cmd":[…],"jump_target"}}`, with optional `diff_sha256`, `kind` one of `speculative-fix|kiln-decision|swarm-gate|sketch-cairn|health-alert|taste-rule` (`kiln-decision` reserved for live Kiln cards without `approve_cmd`), `severity` one of `info|warn|critical`, and `proof_status` one of `verified|pending|failed|none`.
- `onix-flow/state.json`: `{"schema_version":1,"active","since","until","reason"}`, with `reason` `manual` or `focus`.
- `onix-mneme/taste-events.jsonl`: one `{"schema_version":1,"ts","action","card_id","project","kind","note","diff_summary"}` line per approve, reject or override.

Invalid card files are skipped and reported as a degraded `local` source; they never hide valid cards.

**Rationale:** Producers (agents staging fixes, Mneme distillation) need no library, only files, and atomic `rename` writes keep readers from seeing partial JSON. Each taste event is one `O_APPEND` write so concurrent writers cannot interleave lines.

### 2. Aggregation with bounded, cached sources

**Choice:** `onix-deck` runs the four sources on a thread pool. Each remote source is one subprocess with a 2 s timeout (`ONIX_DECK_SOURCE_TIMEOUT`); a timeout or bad output degrades that source only. Kiln, swarm and doctor results are cached under `$XDG_CACHE_HOME/onix-deck/` for 15, 60 and 300 s; `--refresh` and the TUI's `g` bypass the cache, and an action invalidates its source's entry. Cards normalize to the card schema plus `source`/`source_ref`; remote card IDs are stable (`kiln-decision:<identity>`, `swarm-gate:<message id>`, `health-alert:<host>:<check>:<status>:<UTC day>`). Cards sort by severity, then newest first.

Swarm articles become cards only when the subject carries a verdict: `FAIL`, `rejected` or `stalled` (any case) give `warn`; upper-case `PASS` or the word `gate` give `info`. onix-doctor `warn` checks give `warn` cards and `fail` checks give `critical` cards.

**Rationale:** The bar widget polls every 20 s; without the cache each poll would reach Kiln, the swarm server and every fleet peer. Lower-case "pass" is ordinary English and would flood the deck. The day in health-alert IDs lets a dismissal hide today's recurrence without hiding tomorrow's.

### 3. Resolution, archive and snooze

**Choice:** Resolving a card writes `archive/<sanitized id>-<sha256 prefix>.json` (the card plus `resolution: {action, ts, note}`) and deletes a local card file; aggregation skips archived IDs. Snoozes live in `snoozed.json` as `{id: until}` and expire on read. Per kind:

- `kiln-decision`: approve answers with the typed text (default `approve`), reject answers `reject: <note>`, override answers with the note. A failed answer keeps the card.
- Cards with `approve_cmd`: approve shows the argv, warns when `proof_status` is `failed`, asks for confirmation, and runs it with `subprocess` (argv, no shell) in `worktree_path` when that exists. A non-zero exit keeps the card and logs nothing.
- Other cards: approve acknowledges.

Reject and override never execute anything. `--dry-run` reports the plan and changes nothing; in the TUI it removes cards from the session only.

**Rationale:** Answering Kiln keeps the remote decision and the local archive consistent. Logging only successful approvals keeps the taste signal honest.

### 4. Keyboard-first TUI that exits at inbox zero

**Choice:** A curses list with a detail pane. `j`/`k`/arrows move; `a` approve; `r` reject with a note, where Tab records a voice note (`pw-record` 16 kHz mono, `earwig transcribe`) and puts the transcript up for editing; `v` starts with the voice note; `o` override with a required note; `d` opens `diff_path` in `bat` (or `$PAGER`), else `tuicr --working-tree` in `worktree_path`; Enter jumps detached (`kiln`, `rex[:host]`, `herdr:session`, `herdr:target/session`, `window:id`, `repo:path`, a directory, or a URL; without a target, a terminal in `worktree_path`); `s` snoozes 60 min; `g` refreshes; `q`/Esc quits. The loop ends when no card remains. `--spawn` (bound to `Mod+D` and used by the widget) opens the TUI in a terminal with app-id `onix-deck`, which a Niri window rule floats, or only notifies "Inbox zero" when nothing waits.

**Rationale:** Opening an empty window just to have it close flickers, so the empty check happens before spawning. Jumps are detached so the deck stays open for the next card.

### 5. Flow shield and Return Brief

**Choice:** `onix-flow on [--minutes N] [--reason manual|focus]` writes the state file (keeping `since` when already on), records Noctalia's prior DND state and turns DND on only if it was off, and refreshes the cockpit widget. `--minutes` adds `until` and a transient `systemd-run --user` timer (`onix-flow-expire`) that runs `onix-flow off --expired`; readers treat a shield past `until` as off whether or not the timer ran. `off` sets `active: false` and `until` to the end time, restores DND only if the shield turned it on, and builds the Return Brief from `onix-deck --list --json --since <since>`. When cards arrived, it sends them to `ONIX_FLOW_LLM_URL` (default `http://127.0.0.1:8080/v1/chat/completions`, model `qwen3.8-27b`, optional bearer key) with a 3 s `curl --max-time`, strips `<think>` blocks, and accepts exactly three bullets; otherwise a deterministic jq summary gives three bullets (duration and counts, the most urgent card, the kind/severity mix). The brief is printed, saved to `onix-flow/last-brief.md` and sent as a notification. `toggle --deck` (bound to `Mod+Shift+F`) also opens the deck when cards are pending.

**Rationale:** The model only rewords a short, already-ordered list, so the fallback loses little and the 3 s cap keeps the keybinding responsive. Recording the prior DND state means `off` never undoes a Do Not Disturb the user set themselves.

### 6. Calm cockpit while shielded

**Choice:** `fleet-cockpit-status` runs `onix-deck --count --json` in the background (3 s timeout) next to the Kiln probe and reads the flow state. The report adds `flow_shield {active, since, until}`, `deck_count` (null when the deck is unavailable), `deck` (per-severity counts) and `critical` (a failed system unit or a critical card). When the deck is available its count replaces the open-Kiln-decisions alert, since the deck already carries those decisions. `level` becomes `shielded` instead of `attention` while the shield is up and nothing is critical. The widget then shows the `shield` glyph in the normal surface color with no count; the tooltip still lists the alerts, the shield start and the queued count. Left click runs the `deckCommand` setting with `--spawn` while `deck_count > 0`, else `clickCommand` (`onix-jump`).

**Rationale:** Critical problems must still break through deep work; everything else can wait for the Return Brief.

## Risks

- The default model URL is a contract value. On britton-desktop that port is the Underclass proxy and refuses requests without a key, and the Qwen service listens on 8000; set `ONIX_FLOW_LLM_URL`/`ONIX_FLOW_LLM_API_KEY` where the model should write the brief. Until then the fallback writes it.
- `--spawn` assumes a kitty-compatible terminal (`--class`, `--title`, trailing program), as `onix-jump` already does with `--directory`.
- Health-alert dismissals last for the UTC day; a check that keeps failing returns the next day.

## Alternatives Considered

### A Noctalia panel instead of a terminal TUI

A Luau panel would avoid a terminal, but plugin code cannot run the long-lived subprocesses an approval or a voice note needs, and the deck should also work over SSH.

### Let the widget read the card directory itself

Luau can read files, but the deck's source aggregation, archive filtering and snoozes would have to be duplicated; one `--count` call keeps a single implementation.
