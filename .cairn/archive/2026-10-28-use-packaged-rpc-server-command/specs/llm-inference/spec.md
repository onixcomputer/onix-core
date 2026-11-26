## MODIFIED Requirements

### Requirement: Aspen3 Ornith runtime

r[onix.aspen3.ornith.runtime] The system MUST provide a recent llama.cpp ROCm/RPC runtime for `aspen3` Ornith serving, with managed RPC workers invoking the packaged `ggml-rpc-server` directly.

#### Scenario: Recent llama.cpp package builds

r[onix.aspen3.ornith.runtime.package]
- GIVEN the custom `llamacpp-rocm-rpc` package is evaluated
- WHEN it builds
- THEN the package uses a recent upstream llama.cpp tag
- AND it provides `llama-server` for Lemonade
- AND it provides `ggml-rpc-server` for managed RPC workers

#### Scenario: Managed worker commands start the installed executable

r[onix.aspen3.ornith.runtime.worker_command]
- GIVEN a Lemonade RPC worker or standalone llama.cpp RPC worker is configured
- WHEN its rendered command runs with the selected package
- THEN it starts an RPC listener using the installed `ggml-rpc-server`
- AND a native RPC client can discover the worker device without a compatibility alias
