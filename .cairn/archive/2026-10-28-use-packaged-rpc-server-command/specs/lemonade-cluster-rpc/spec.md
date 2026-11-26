## MODIFIED Requirements

### Requirement: RDMA-capable llama.cpp RPC package

r[onix.lemonade.cluster_rpc.package] The system MUST build the ROCm llama.cpp package with RPC and libibverbs support so RPC can auto-negotiate RDMA when the runtime network supports it.

#### Scenario: Package exposes RPC binaries

r[onix.lemonade.cluster_rpc.package.binaries]
- GIVEN `pkgs.llamacpp-rocm-rpc` is built
- WHEN a maintainer inspects the package output
- THEN `llama-server` is present
- AND `ggml-rpc-server` is present

#### Scenario: Package links libibverbs for RDMA negotiation

r[onix.lemonade.cluster_rpc.package.rdma]
- GIVEN the package is built on Linux
- WHEN the RPC backend is linked
- THEN libibverbs is available to the build
- AND `GGML_RPC_RDMA` is enabled for the RPC backend

### Requirement: Lemonade RPC worker service

r[onix.lemonade.cluster_rpc.worker] The Lemonade module MUST start a managed `lemonade-rpc-worker.service` when RPC worker mode is enabled.

#### Scenario: Worker binds to selected cluster address

r[onix.lemonade.cluster_rpc.worker.bind_selected]
- GIVEN `clusterRpcWorker` is enabled and cluster-network metadata provides a local address
- WHEN the worker service is rendered
- THEN `ggml-rpc-server` binds to that local address and `clusterRpcPort`
- AND the firewall permits the RPC port

#### Scenario: Worker bind host can be explicit

r[onix.lemonade.cluster_rpc.worker.bind_explicit]
- GIVEN `clusterRpcWorker` is enabled with `clusterRpcBindHost`
- WHEN the worker service is rendered
- THEN `ggml-rpc-server` binds to the explicit host and `clusterRpcPort`

#### Scenario: Worker without bind address fails closed

r[onix.lemonade.cluster_rpc.worker.no_bind]
- GIVEN `clusterRpcWorker` is enabled without `clusterRpcBindHost` or cluster-network local address
- WHEN the Lemonade module evaluates
- THEN evaluation fails with a clear bind-address diagnostic
