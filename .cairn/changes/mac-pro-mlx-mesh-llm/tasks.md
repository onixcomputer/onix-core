## Implementation

- [x] [serial] Implement `machines/britton-mac-pro/mlx-serve.py` and `machines/britton-mac-pro/mlx-serve.nix` providing declarative `mlx-fast` CLI, `mac-pro-mlx-serve.service`, and `mesh-llm-private-inference` joiner configuration. r[onix.britton-mac-pro.mlx-fast-declarative] r[onix.britton-mac-pro.mlx-openai-server] r[onix.britton-mac-pro.mesh-llm-joiner]
- [x] [serial] Import `./mlx-serve.nix` from `machines/britton-mac-pro/configuration.nix` and verify unit tests plus Nix evaluation. r[onix.britton-mac-pro.mlx-fast-declarative] r[onix.britton-mac-pro.mlx-openai-server] r[onix.britton-mac-pro.mesh-llm-joiner]

## Verification

- [ ] [serial] Deploy `britton-mac-pro` from `main`, stage the root-only Mesh-LLM invite token, and verify live Honeykrisp completions locally and across Mesh-LLM from `britton-desktop`. r[onix.britton-mac-pro.mlx-openai-server] r[onix.britton-mac-pro.mesh-llm-joiner]
