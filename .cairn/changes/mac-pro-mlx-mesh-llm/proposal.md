## Why

`britton-mac-pro` has a 76-core Apple M2 Ultra GPU (Honeykrisp Vulkan, 62 GiB default Vulkan heap) and 189 GiB unified memory, yet its fast `omarchy-mlx` v0.7.55 runtime lives only in an imperative profile (`/nix/var/nix/profiles/mlx-fast`) and GPU inference is only reachable via on-demand SSH `mlx-review`. Meanwhile the private `mesh-llm-private-inference` cluster has no Apple Silicon MLX node.

## What Changes

- Declaratively install the pinned `omarchy-mlx` v0.7.55 (`mlx-fast`) CLI tools (`mlx-omarchy`, `mlx-omarchy-info`) on `britton-mac-pro`.
- Add a hardened, unprivileged `mac-pro-mlx-serve.service` serving an OpenAI-compatible HTTP API (`/health`, `/v1/models`, `/v1/chat/completions` with streaming and non-streaming modes) on `127.0.0.1:13305` backed by `omarchy-mlx` v0.7.55 + vendored `mlx-lm` 0.31.3 on the physical M2 Ultra Honeykrisp GPU, defaulting to the already-pinned `Qwen3-4B-Instruct-2507-4bit` checkpoint (`mac-pro/qwen3-4b-4bit`) with optional local model override via `/var/lib/mac-pro-mlx-serve/override.env`.
- Wire `britton-mac-pro` as a `mesh-llm-private-inference` joiner via `modules/mesh-llm/mk-nixos-config.nix` binding to `100.106.23.67:47916` and advertising `http://127.0.0.1:13305/v1`, gated on a root-only invite token file outside Git and the Nix store (`/var/lib/mac-pro-mesh-llm/invite-britton-desktop`).

## Impact

No Clan SOPS secrets are added to `britton-mac-pro`. The existing `mlx-review` SSH endpoint, kernel, bootloader, and management routes remain unchanged; the `mesh-llm` sidecar only starts once the operator stages the root-only invite token.
