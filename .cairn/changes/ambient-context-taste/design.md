## Context

mneme 0.1.0 exposes bounded recall through `mneme agent mcp` (`mneme_recall`, session-file scope allowlist) and source-first writes through `mneme document import`. The live vault is `~/.local/share/mneme/<host>`.

## Decisions

### Stdlib Python, one source directory

`onix-ctx`, `onix-ask` and `onix-taste` are stdlib Python scripts sharing `mneme_bridge.py`. Home Manager copies the directory into one store path, byte-compiles it at build time, and wraps each entry point with `writeShellApplication` so `git` (and `wl-clipboard` on Linux) are pinned while the user PATH still supplies `mneme`, `niri`, `herdr` and `omp`.

### Probes are concurrent and individually bounded

Each probe (window, clipboard, git, mneme) runs in a thread with its own timeout and returns `status: unavailable` instead of failing. Clipboard text is capped at 4 KiB and dropped whole when it matches a credential pattern or a long mixed-case high-entropy token; lowercase hex/base32 (git and Nix hashes) is kept.

### mneme access

Recall writes a 0600 session file per (vault, scope) under `~/.local/state/onix-mneme/sessions/` and calls `mneme_recall` with lexical mode and a 2 s process timeout. Distilled rules are rendered to `working/taste/<project>.adoc` and imported with a content-derived idempotency key under `project:<name>`; the returned document id is reused on later imports. Recalled text is labelled untrusted data.

### Deterministic distillation

Rules are a pure function of the summary: per project and kind, rejections plus overrides at or above `--min-support` that outnumber approvals yield an `avoid` rule, the converse a `prefer` rule, with a content-derived id. `--dry-run` prints the full plan, including document bodies, with no wall-clock fields and no writes. The watermark (event count, latest timestamp, project filter) advances only after every import succeeds; `--if-new` skips when it is unchanged.

### Decision cards

`onix-taste card` reads distill JSON and writes `~/.local/state/onix-mneme/decision-cards/<card_id>.json` only when `new_rules` is non-empty. Replies are ordinary taste events naming that `card_id`, which closes the loop.

### Orchestration

The multi-stage pipeline is a Lattice workflow using a native `condition` node (`contains:"has_new_rules": true`). The timer runs the single `distill --if-new` step.

## Risks

- Lexical recall misses paraphrases; recall never establishes absence.
- Herdr auto-targeting needs a focused or single agent; otherwise `--herdr-target` is required.
