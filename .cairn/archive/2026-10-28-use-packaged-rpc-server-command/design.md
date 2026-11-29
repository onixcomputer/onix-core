## Context

The built b9859 package exposes `ggml-rpc-server` and no `llama-rpc-server`.
Executing the old configured path reproduces `FileNotFoundError`. The package
store path is unchanged by the independent removal of its redundant empty
patch reset, so the command mismatch predates that cleanup.

## Decisions

### Use the installed command directly

Change the two worker command constructors and the corresponding setting
help text to `ggml-rpc-server`. Do not add a compatibility alias, rename public
settings, or change the selected package. The RPC protocol and existing
host/port/cache/device arguments remain unchanged.

### Verify real rendered worker commands

Reuse the repository's Clan service role evaluation pattern, with settings
resolved through each role's interface. Start the resulting commands on
loopback with isolated state and use the packaged `llama-server` client to
query the worker. Exercise both worker constructors, not a replacement command.

## Risks / Trade-offs

- GPU and RDMA execution require hardware absent from the local CPU smoke.
  This change only corrects executable selection; those runtime flags stay put.
- A future upstream executable rename needs another explicit caller migration,
  rather than silently creating an alias.

## Verification

- The old configured `llama-rpc-server` path reproduced `FileNotFoundError`;
  the built b9859 package installs `ggml-rpc-server` instead.
- Evaluated both actual Clan service roles through their settings interfaces.
  Built the resulting Lemonade worker wrapper; the standalone role selects the
  already-built RPC executable directly. Bind, port, and cache arguments stayed
  unchanged apart from loopback smoke settings.
- Started both rendered commands with isolated temporary state. Each reported
  RPC server v4.0.1 and the local CPU device, using TCP with RDMA negotiation
  enabled. The packaged `llama-server --rpc <endpoint> --list-devices` exited
  successfully for both workers and reported:
  - Lemonade: `RPC0: 127.0.0.1:50325 (190845 MiB, 190845 MiB free)`.
  - Standalone: `RPC0: 127.0.0.1:38311 (190845 MiB, 190845 MiB free)`.
- The smoke used package output
  `/nix/store/v4wmhayz122mlh67ki1zpcykrmam7f8s-llamacpp-rocm-rpc-9859`
  and the rendered Lemonade wrapper
  `/nix/store/y381hlx4wh479kibhnxd4k4ac5n603yz-lemonade-rpc-worker`.
- `nixfmt --check`, `deadnix --no-lambda-pattern-names --fail`, and `statix check`
  passed for both changed Nix modules. The role evaluations parsed the updated
  Nickel schema. No permanent test was added for a literal executable rename.
- GPU discovery was explicitly disabled for these local CPU probes. The ROCm
  backend's no-device diagnostic is expected on this workstation. GPU inference,
  RDMA traffic, remote hosts, and managed service activation were not exercised.

- Native Cairn proposal, design, and tasks gates passed for this change. The
  broader workaround-retirement change's tasks gate also passed; its remaining
  llama.cpp test-bypass task is intentionally still open.
