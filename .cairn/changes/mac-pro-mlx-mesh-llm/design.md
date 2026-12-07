## Design

### Declarative `mlx-fast` runtime

Reuse the exact nixpkgs cohort (`4fe25e12eb9f4c744966dd3de5a05246cf098601`), `omarchy-mlx` v0.7.55 wheel (`0.32.4.dev202611272152+d75a3d0a`), vendored `mlx-lm` 0.31.3 wheelset, and `Qwen3-4B-Instruct-2507-4bit` checkpoint hashes already pinned by `onixpkgs`'s `pkgs.mlx-review`. Expose declarative `mlx-omarchy` and `mlx-omarchy-info` wrappers in `environment.systemPackages` so the runtime is GC-rooted and reproducible without imperative profiles.

### Persistent MLX-Vulkan OpenAI server (`mac-pro-mlx-serve`)

`machines/britton-mac-pro/mlx-serve.py` runs under a dedicated unprivileged `mlx-serve` system user (group `render`) bound strictly to `127.0.0.1:13305`:

- Verifies physical Apple M2 Ultra Honeykrisp GPU dispatch (`apple,t6022`, `G14D`, `architecture == "honeykrisp"`) on startup; refuses CPU or software Vulkan fallback.
- Loads the pinned offline checkpoint (`HF_HUB_OFFLINE=1`, `TRANSFORMERS_OFFLINE=1`) or an operator-supplied local MLX model directory via optional `/var/lib/mac-pro-mlx-serve/override.env` (`MLX_SERVE_MODEL_DIR`, `MLX_SERVE_MODEL_ID`, `MLX_SERVE_MAX_TOKENS`), making it straightforward to promote larger 30B–120B quantized MLX checkpoints into the 189 GiB unified memory later.
- Serializes GPU inference under a single lock and reuses block-aligned (`CHUNK = 512`) causal KV cache entries (LRU up to 2 entries / 3 GiB) using the same full-block trim invariant qualified in `mlx-review`.
- Implements `/health`, `/v1/models`, and `/v1/chat/completions`. For `stream: true`, writes each complete `data: {...}\n\n` SSE event in one atomic chunk (`wfile.write` + `wfile.flush`) so Mesh-LLM 0.72.2's `openai-endpoint` plugin never sees split SSE events across chunks.

### Private Mesh-LLM joiner

`machines/britton-mac-pro/mlx-serve.nix` invokes `../../modules/mesh-llm/mk-nixos-config.nix` directly with:

- `instanceName = "mesh-llm-private-inference"`, `mode = "joiner"`, `nodeName = "britton-mac-pro"`, `meshName = "onix-private-inference"`
- `meshBindAddress = "100.106.23.67"`, `meshPort = 47916`, `apiPort = 9337`, `consolePort = 3131`
- `endpointUrl = "http://127.0.0.1:13305/v1"`, `backendUnit = "mac-pro-mlx-serve.service"`
- `joinTokens = [ { name = "invite-britton-desktop"; path = "/var/lib/mac-pro-mesh-llm/invite-britton-desktop"; } ]`
- `systemd.services.mesh-llm-mesh-llm-private-inference.unitConfig.ConditionPathExists = "/var/lib/mac-pro-mesh-llm/invite-britton-desktop";` so activation succeeds cleanly before the invite file is staged and secrets stay outside Nix and Git.

## Verification

1. Unit test `mlx-serve.py` HTTP routing, OpenAI response schema, and atomic SSE framing locally.
2. Evaluate `nixosConfigurations.britton-mac-pro` and pass Cairn gates.
3. Deploy `britton-mac-pro`, stage the root-only invite token, verify physical Honeykrisp GPU completions via `127.0.0.1:13305/v1/chat/completions` (streaming and non-streaming), and verify `britton-desktop`'s Mesh-LLM (`127.0.0.1:3131/api/status` and `127.0.0.1:9337/v1/models`) discovers `britton-mac-pro` and completes a routed request to `mac-pro/qwen3-4b-4bit`.
