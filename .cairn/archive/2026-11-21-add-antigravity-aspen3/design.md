## Context

The `llm-agents` Clan module maps package names from Nickel settings to `inputs.llm-agents.packages.${system}` and installs them in `environment.systemPackages`. Its list-typed settings merge Aspen3's existing `grok-bot` selection with the shared `pi`, `openspec`, and `hermes-agent` set. Separate instances supply `omp` and `qwen-code`.

## Decision

Add `antigravity-cli` and `antigravity-hub` to the existing Aspen3-only list. The former exposes `bin/agy`; the latter is Google's official desktop application, exposing `bin/antigravity`, a desktop entry, icon, and `antigravity://` handler. Keep upstream packaging unchanged; no new input, overlay, wrapper, settings field, or Home Manager convention is needed.

## Verification

Evaluate the selected packages from Aspen3's effective NixOS configuration and compare their output paths with the pinned input. Check that all other NixOS machines remain free of these additions and that Aspen3 retains its existing agents. Build the two selected packages, run the CLI's help command, and inspect the packaged desktop entry and launcher. Run the Cairn proposal, design, and tasks gates and repository lifecycle validation.

## Risks and Non-goals

Both packages are proprietary binaries from Google, accepted through the existing llm-agents package set. Google sign-in, provider approvals, launching an authenticated session, and a full-system deployment are outside this configuration-only change. The shared working tree contains unrelated machine changes, so no system switch is performed.
