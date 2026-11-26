# Prepare isolated Spark optimization experiments

## Why

The operator has a working three-host native NixOS DeepSeek TP3 service and wants the proposed optimization experiments prepared, not adopted. Existing rollout scripts recreate containers and use defaults that differ from the running RDMA deployment. They are not a safe benchmark interface.

## What changes

- Add an isolated, offline-by-default benchmark and experiment package under `scripts/spark-optimization/`.
- Author candidate profiles and representative correctness workloads in Nickel. Prepare independent batching, speculative drafting, context, concurrency and GPU-clock comparisons without importing them into any machine configuration.
- Record the actual pinned runtime and validate speculative configuration/graph compatibility within explicitly bounded CPU-only checks, not a GPU rollout.
- Measure client streaming latency honestly, actual token usage, aggregate throughput, resource observations and separately supplied wall energy. Distinguish preparation, synthetic harness validation and actual model performance.
- Document explicit execution, maintenance, admission and recovery boundaries in the existing Spark runbook.

## Capability and ownership

Immediate outcome: reviewable candidate plans and a locally exercised runner, with no production cutover. Durable capability: repeatable, correctness-gated comparisons against the operator's DeepSeek service, with clear measurement provenance and no dependence on a workstation-private launch script. onix-core operators own the package and any later maintenance decision. Current consumers are the three native Sparks described in `docs/dgx-machines.md`. Adoption requires a separate explicit request and a full-group maintenance window where needed. Repeatability evidence is the exported Nickel policy, pinned-runtime observations, local CLI smoke and behavioral checks, not a speedup claim.

## Non-goals

No active inventory, machine configuration, flake/lock or launcher changes. No deployment, container/service restart, production inference/load test, clock write, cache flush, kernel/driver upgrade, firmware/EFI/GRUB write or reboot. No claim that a prepared candidate improves performance or that CPU-only configuration validation proves a successful GPU launch. No removal of the existing long-context capability without a separate decision.
