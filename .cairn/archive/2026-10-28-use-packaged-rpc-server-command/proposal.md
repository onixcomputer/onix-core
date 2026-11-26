## Why

The selected `llamacpp-rocm-rpc` output installs `ggml-rpc-server`, but the
Lemonade and standalone RPC worker modules invoke the absent
`llama-rpc-server`. Starting either configured worker therefore fails before
an RPC listener can start. The existing package and inference specifications
also describe the obsolete compatibility command.

## What Changes

- Point both worker modules directly at the installed `ggml-rpc-server`.
- Update Lemonade setting descriptions and the affected RPC contracts.
- Verify the rendered commands against the actual packaged binary and a native
  loopback RPC client, without introducing an alias or changing package pins.

## Impact

- Existing worker options, ports, cache flags, model choices, and GPU ownership
  are unchanged. This change does not deploy or restart managed services.
- Local runtime verification uses the CPU device; it does not claim GPU or RDMA
  inference verification.

## Affected Specs

- `lemonade-cluster-rpc`: packaged executable and worker command contracts.
- `llm-inference`: managed RPC workers use the installed command directly.
