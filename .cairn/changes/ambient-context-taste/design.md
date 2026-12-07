## Context

mneme 0.1.0 exposes bounded recall through `mneme agent mcp` (`mneme_recall`, session-file scope allowlist) and source-first writes through `mneme document import`. The live vault is `~/.local/share/mneme/<host>`.

## Decisions

### Stdlib Python, one source directory

`onix-ctx`, `onix-ask` and `onix-taste` are stdlib Python scripts sharing `mneme_bridge.py`. Home Manager copies the directory into one store path, byte-compiles it at build time, and wraps each entry point with `writeShellApplication` so `git` (and `wl-clipboard` on Linux) are pinned while the user PATH still supplies `mneme`, `niri`, `herdr` and `omp`.

### Probes are concurrent and individually bounded

Each probe (window, clipboard, git, mneme) runs in a thread with its own timeout and returns `status: unavailable` instead of failing. Clipboard text is capped at 4 KiB and dropped whole when it matches a credential pattern or a long mixed-case high-entropy token; lowercase hex/base32 (git and Nix hashes) is kept.

### mneme access

Recall writes a 0600 session file per (vault, scope) under `~/.local/state/onix-mneme/sessions/` and calls `mneme_recall` with lexical mode and a 2 s process timeout. Bounded partial recall results are preserved with `status: partial` rather than discarded as hard errors. Distilled rules are rendered to `working/taste/<project>.adoc` and imported with a content-derived idempotency key under `project:<name>`; the returned document id is reused on later imports. Recalled text is labelled untrusted data. When mneme or its vault is unavailable, `distill` and `sync` exit 0 with `{"status": "skipped", "reason": "mneme_unavailable"}` without advancing the watermark.

### Deterministic distillation & durable watermark

Rules are a pure function of the summary: per project and kind, rejections plus overrides at or above `--min-support` that outnumber approvals yield an `avoid` rule, the converse a `prefer` rule, with a content-derived id. `--dry-run` prints the full plan, including document bodies, with no wall-clock fields and no writes. When new rules are proposed, `distill` persists undelivered proposals atomically (`0600`) to `~/.local/state/onix-mneme/pending-proposals.json` and does NOT advance the watermark; the watermark and emitted-rule registry advance only after `onix-taste card` atomically writes all Decision Cards.

### Decision cards

`onix-taste card` reads distill JSON (or `pending-proposals.json`) and atomically (`0600` temp file + `os.replace`) writes one schema-v1 `taste-rule` Decision Card per project into `$XDG_STATE_HOME/onix-deck/cards/taste-<project-slug>-<hash>.json` (default `~/.local/state/onix-deck/cards/`), then commits the watermark and clears `pending-proposals.json`. Replies in `onix-deck` append ordinary taste events to `taste-events.jsonl`, closing the loop.

### Context routing & egress safety

`onix-ask --target local` talks strictly to the loopback local LLM endpoint (`ONIX_LOCAL_LLM_URL`, default `http://127.0.0.1:8000/v1`) and fails closed if unreachable. External or tool-capable boundaries (`--target remote`, `--allow-remote`, `--target herdr`, `--target omp`) strip clipboard and mneme recall unless `--include-clipboard` / `--include-recall` are explicitly passed, print a destination and included-fields preview to stderr, and deliver sensitive envelopes via private `0600` files rather than process `argv`.

### Orchestration

The multi-stage pipeline is a Lattice workflow (`workflows/ambient/taste-distill.ncl`) using a native `condition` node (`contains:"has_new_rules": true`) feeding `onix-taste card --commit-watermark`. The Linux daily user timer runs `onix-taste sync --if-new`, executing the complete summary → distill → atomic card emission + watermark commit pipeline end-to-end.

## Risks

- Lexical recall misses paraphrases; recall never establishes absence.
- Herdr auto-targeting needs a focused or single agent; otherwise `--herdr-target` is required.
