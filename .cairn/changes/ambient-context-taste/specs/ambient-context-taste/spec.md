## ADDED Requirements

### Requirement: Bounded ambient context collection

r[onix.ambient-context.collect] `onix-ctx` MUST collect the focused window, clipboard snippet, git state and mneme recall concurrently, bound every probe by a timeout (mneme at most 2 s), and report an absent or failing probe as unavailable rather than failing.

#### Scenario: Collect without mneme

r[onix.ambient-context.collect.degrade]
- GIVEN mneme is not installed or no vault exists
- WHEN `onix-ctx --json` runs inside a git repository
- THEN it exits 0 with git state and `mneme.status` set to `unavailable`

### Requirement: Clipboard redaction

r[onix.ambient-context.redaction] `onix-ctx` MUST cap clipboard text at 4 KiB and MUST omit the whole clipboard when it matches a private key, token, credential assignment or long mixed-case high-entropy pattern.

#### Scenario: Private key on the clipboard

r[onix.ambient-context.redaction.key]
- GIVEN the clipboard holds a PEM private key
- WHEN context is collected
- THEN the clipboard entry reports `redacted` with a reason and contains no clipboard text

### Requirement: Context-routed asks

r[onix.ambient-context.ask] `onix-ask` MUST wrap the intent and the `onix-ctx --json` envelope, marked as untrusted data, and deliver it to the selected target (`local`, `remote`, `herdr`, `omp`, or `stdout`). `--target local` MUST restrict inference to a loopback local endpoint and fail closed when unreachable; crossing a remote or tool-capable boundary (`remote`, `herdr`, `omp`, or `--allow-remote`) MUST print a destination and included-fields preview, omit clipboard and recall unless `--include-clipboard` / `--include-recall` are explicitly passed, and MUST NOT pass sensitive context envelopes in process `argv`.

#### Scenario: Print the envelope

r[onix.ambient-context.ask.stdout]
- WHEN `onix-ask --target stdout "explain"` runs
- THEN stdout holds the context envelope followed by `Intent: explain`

#### Scenario: Local target fails closed

r[onix.ambient-context.ask.local-fail-closed]
- GIVEN no local model server is reachable on the configured loopback endpoint
- WHEN `onix-ask --target local "explain"` runs without `--allow-remote`
- THEN it exits non-zero without contacting any external provider

### Requirement: Taste journal contract

r[onix.taste.journal] `onix-taste record` MUST append exactly one validated schema_version 1 event with fields `ts`, `action` (approve, reject or override), `card_id`, `project`, `kind`, `note` and `diff_summary` to `~/.local/state/onix-mneme/taste-events.jsonl`, and MUST refuse invalid events without writing.

#### Scenario: Invalid timestamp

r[onix.taste.journal.invalid]
- WHEN `onix-taste record` receives a non-RFC 3339 `--ts`
- THEN it exits non-zero and the journal is unchanged

### Requirement: Deterministic distillation into mneme and Decision Cards

r[onix.taste.distill] `onix-taste distill` MUST derive rules deterministically from repeated signals, import them into mneme per project scope, persist undelivered proposals in `$XDG_STATE_HOME/onix-mneme/pending-proposals.json` without advancing the watermark until `onix-taste card` atomically writes schema-v1 `taste-rule` Decision Cards into `$XDG_STATE_HOME/onix-deck/cards/`, skip cleanly (exit 0, `reason: mneme_unavailable`) without advancing the watermark when mneme or its vault is absent, and under `--dry-run` print identical JSON for identical input without writing.

#### Scenario: Dry run is repeatable

r[onix.taste.distill.dry-run]
- GIVEN an unchanged journal
- WHEN `onix-taste distill --dry-run` runs twice
- THEN both outputs are byte-identical and neither mneme nor the watermark changes

### Requirement: Causal recall

r[onix.taste.recall] `onix-taste recall` MUST answer a question with bounded mneme recall (preserving bounded `partial` results distinctly from hard `error`s) for the project scopes involved and matching taste journal events, labelling recalled text as untrusted.

#### Scenario: Ask why a change was made

r[onix.taste.recall.why]
- GIVEN reject events about `scx_bpfland` on aspen3
- WHEN `onix-taste recall "why did we disable scx_bpfland on aspen3?"` runs
- THEN those events are listed

### Requirement: Lattice distillation workflow

r[onix.taste.workflow] The `taste-distill` Lattice workflow MUST chain summary, distillation and a native condition so schema-v1 `taste-rule` decision cards are atomically emitted to `$XDG_STATE_HOME/onix-deck/cards/` and the watermark committed only when distillation reports new rules.

#### Scenario: No new rules

r[onix.taste.workflow.gate]
- GIVEN distillation reports `has_new_rules: false`
- THEN the decision-card node does not run

### Requirement: Cross-platform packaging

r[onix.ambient-context.packaging] Every brittonr Home Manager profile MUST install the three tools and the workflow at `~/.config/onix/workflows/ambient/taste-distill.ncl`; Linux profiles MUST add a persistent daily `onix-taste-distill` user timer running the end-to-end `onix-taste sync --if-new` delivery pipeline.

#### Scenario: Darwin evaluation

r[onix.ambient-context.packaging.darwin]
- WHEN britton-air's toplevel is evaluated
- THEN evaluation succeeds with the tools installed and no systemd units
