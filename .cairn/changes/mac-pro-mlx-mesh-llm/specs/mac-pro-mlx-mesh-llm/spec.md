## ADDED Requirements

### Requirement: Declarative mlx-fast v0.7.55 CLI on the Mac Pro

r[onix.britton-mac-pro.mlx-fast-declarative] `britton-mac-pro` MUST declaratively install `mlx-omarchy` and `mlx-omarchy-info` pinned to the verified `omarchy-mlx` v0.7.55 wheel targeting the NixOS Honeykrisp Vulkan ICD.

#### Scenario: Declarative mlx-omarchy selects the physical M2 Ultra GPU

- **GIVEN** `britton-mac-pro` activates the NixOS generation
- **WHEN** an operator invokes `mlx-omarchy-info` or `mlx-omarchy` from the system PATH
- **THEN** it executes Python 3.14 with `omarchy-mlx` v0.7.55 on the Honeykrisp M2 Ultra GPU without relying on imperative profiles

### Requirement: Persistent local MLX-Vulkan OpenAI server

r[onix.britton-mac-pro.mlx-openai-server] `britton-mac-pro` MUST run an unprivileged `mac-pro-mlx-serve.service` bound to `127.0.0.1:13305` serving `/health`, `/v1/models`, and `/v1/chat/completions` (non-streaming and atomic single-chunk SSE streaming) on the physical M2 Ultra Honeykrisp GPU, with optional local model override via `/var/lib/mac-pro-mlx-serve/override.env`.

#### Scenario: Local OpenAI chat completion runs on physical Honeykrisp GPU

- **GIVEN** `mac-pro-mlx-serve.service` is active on `britton-mac-pro`
- **WHEN** a client sends a streaming or non-streaming `POST /v1/chat/completions` request to `http://127.0.0.1:13305/v1/chat/completions`
- **THEN** the server executes inference on the physical M2 Ultra Honeykrisp GPU and returns a valid OpenAI-compatible response

### Requirement: Private Mesh-LLM joiner on the Mac Pro

r[onix.britton-mac-pro.mesh-llm-joiner] `britton-mac-pro` MUST configure `mesh-llm-mesh-llm-private-inference.service` as a `joiner` bound to `100.106.23.67:47916` advertising `http://127.0.0.1:13305/v1` and gated on a root-only invite token file outside Git and the Nix store.

#### Scenario: Fleet peer routes inference to the Mac Pro through Mesh-LLM

- **GIVEN** the root-only invite token is staged on `britton-mac-pro` and `mesh-llm-mesh-llm-private-inference.service` is running
- **WHEN** `britton-desktop` queries `/v1/models` and sends a chat completion for `mac-pro/qwen3-4b-4bit` through `http://127.0.0.1:9337`
- **THEN** `britton-mac-pro` appears as a live Mesh-LLM peer and serves the completion over the private tailnet mesh
