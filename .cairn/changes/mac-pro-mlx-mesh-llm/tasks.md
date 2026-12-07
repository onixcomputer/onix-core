## Implementation

- [x] [serial] Implement `machines/britton-mac-pro/mlx-serve.py` and `machines/britton-mac-pro/mlx-serve.nix` providing declarative `mlx-fast` CLI, `mac-pro-mlx-serve.service`, and `mesh-llm-private-inference` joiner configuration. r[onix.britton-mac-pro.mlx-fast-declarative] r[onix.britton-mac-pro.mlx-openai-server] r[onix.britton-mac-pro.mesh-llm-joiner]
- [x] [serial] Import `./mlx-serve.nix` from `machines/britton-mac-pro/configuration.nix` and verify unit tests plus Nix evaluation. r[onix.britton-mac-pro.mlx-fast-declarative] r[onix.britton-mac-pro.mlx-openai-server] r[onix.britton-mac-pro.mesh-llm-joiner]
  - Passed Python HTTP/SSE unit tests (validating `/health`, `/v1/models`, non-streaming completions, and unchunked atomic SSE streaming) and Cairn validation/gates (0 issues).

## Verification

- [x] [serial] Deploy `britton-mac-pro` from `main`, stage the root-only Mesh-LLM invite token, and verify live Honeykrisp completions locally and across Mesh-LLM from `britton-desktop`. r[onix.britton-mac-pro.mlx-openai-server] r[onix.britton-mac-pro.mesh-llm-joiner]
  - Activated `system-198-link` (`7x5lpkgq3qc5qb7g6bbwn7l478ps9h8p`) via `onix-deploy --backend clan` with 0 failed units. Declarative `/run/current-system/sw/bin/mlx-omarchy` and `mlx-omarchy-info` installed.
  - Verified `mac-pro-mlx-serve.service` active on `Apple M2 Ultra (G14D B1)` (`Honeykrisp`), answering `/health`, `/v1/models`, and both non-streaming (`MAC_PRO_MLX_OK`) and streaming (`STREAM_OK`) `/v1/chat/completions`.
  - Staged root-only `/var/lib/mac-pro-mesh-llm/invite-britton-desktop` (`0700`/`0400`) and started `mesh-llm-mesh-llm-private-inference.service` (`node_id: 0b8a658440`), joining all 5 peers on `onix-private-inference`.
  - Verified end-to-end routing from `britton-desktop` (`http://127.0.0.1:9337/v1/models` and `/v1/chat/completions`) for `mac-pro/qwen3-4b-4bit`: both non-streaming (`MESH_TO_MAC_PRO_OK`) and streaming (`MESH_STREAM_OK`) completed cleanly across the tailnet mesh.
