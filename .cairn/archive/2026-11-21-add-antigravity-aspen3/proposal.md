## Why

Aspen3 needs Google's Antigravity terminal agent and desktop app. The existing pinned `numtide/llm-agents.nix` input already provides both packages.

## What Changes

- Extend Aspen3's existing machine-specific `llm-agents` package list with `antigravity-cli` (`agy`) and `antigravity-hub` (`antigravity`).
- Preserve Grok Bot, the shared agent set, and every other machine's package selection.
- Reuse the existing input and packaged desktop entry without changing the lock, overlays, or global licensing policy.

## Impact

Only `inventory/services/services.ncl` and this Cairn change are affected. This is a declarative package addition; it does not authorize switching the rest of the shared working tree onto Aspen3 or enrolling a Google account.
