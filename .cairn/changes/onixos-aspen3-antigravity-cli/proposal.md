## Why

aspen3 booted OnixOS on 2026-12-17 (generation `qjahxmiiybp344da6glzxcp7jcfcmx5w`, built from onix-core `8e6f0e31-dirty`). Its system profile has no `agy`. Under NixOS, the `llm-agents` Clan instance installed `antigravity-cli` on aspen3 (the llm-agents-tools requirement `onix.llm_agents.antigravity.scope`), and Antigravity sessions on aspen3 run through `agy`. The OnixOS port carried `omp` (through `kiln-fleet-agent`) but no service installs the Antigravity CLI.

## What Changes

- Add `onixos/services/antigravity-cli.ncl`, a `host` role that puts the `antigravity-cli` package in the system profile.
- Add an `antigravity-cli` instance for aspen3 in `onixos/host/aspen3-inventory.ncl`.
- Add `antigravity-cli` to `onixos/host/aspen3-packages.json` and `onixos/host/aspen3-catalog.lock.ncl`. The store path is the one the pinned llm-agents input (`4b055ea0`) builds, which NixOS generation 247 installs.
- Add the llm-agents flake's own binary cache, `https://cache.numtide.com` (`niks3.numtide.com-1`), to aspen3's index caches: neither existing cache holds the package.
- Register the module in `onixos/tests.ncl`. Drop the exact package counts in the aspen3 catalog test; the index/lock parity and service-package coverage assertions already fail when an entry is missing.
- Build the aspen3 generation with Mantle and activate it on the running host.

## Impact

Only aspen3's OnixOS host build changes. The Clan/NixOS configuration, other hosts' indexes and locks, and the llm-agents input are unchanged. `antigravity-hub`, `agy-second`, and the other llm-agents packages (Claude Code, Codex, OpenCode, Grok) are still missing from the OnixOS profile and are out of scope.
