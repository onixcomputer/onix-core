## Why

Aspen3's login shell selects a user-profile OMP 18.3.0 ahead of the system's 18.12.5. The Underclass extension intersects a fixed eight-ID list with OMP's bundled Codex catalog, exposing only four models on the system package and excluding newer Codex models. The user's model picker also lists individual Anthropic models instead of allowing the complete provider catalog.

## What Changes

- Advance only the shared `llm-agents` input to the revision packaging OMP 18.12.6 and replace Aspen3's existing user-profile OMP entry with that package.
- Discover all Codex models from Underclass's authenticated `/v1/models` API, using server-advertised names and token limits and bundled OMP capability metadata when available.
- Merge the updated OMP Codex IDs into the serving pool's existing Codex catalog through its authenticated admin API, preserving existing entries and other backends. Verify newly added models through actual inference rather than assuming catalog visibility proves access.
- Activate the evaluated provider artifact on Aspen3 without switching unrelated NixOS/Home Manager configuration, and retain it with a Nix GC root.
- Allow every `underclass` and `anthropic` model in the existing user picker configuration while preserving unrelated settings, credentials, model roles and extensions.

## Impact

The user requested an OMP update on Aspen3 with all OpenAI models through Underclass and all Anthropic models available. No OAuth enrollment, credential copying, shared model-service restart, banked-credit reset, or full-machine activation is part of this change. The shared input pin affects future package evaluations on other machines; only Aspen3's selected OMP package and extension and the serving pool's Codex catalog metadata are activated here.
