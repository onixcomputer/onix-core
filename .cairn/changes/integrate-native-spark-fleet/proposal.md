# Integrate the running native Spark fleet

## Why

The operator's three GB10 Sparks now run verified native NixOS configurations outside onix-core. They need the same durable machine inventory and repeatable build/deploy interface as the rest of the fleet, without reinstalling a disk or interrupting their three-rank DeepSeek service.

## What changes

- Admit spark-e442, spark-6d1b, and spark-a0a0 to the ordinary Nickel/Clan machine inventory.
- Import the pinned spark-nixos hardware and Kindling modules through a native-host tag, separate from the existing empty DGX/Devenv installation inventory.
- Preserve the validated signed Canonical kernel/driver cohort, networkd fabric routing, separate native root, DGX OS fallback, Docker/model data, non-root SSH access, and persistent 2200 MHz GPU ceiling.
- Exercise repository-owned host builds and the supported deployment interface. Retain bounded before/after observations and real inference evidence.

## Capability and ownership

Immediate outcome: all three running Sparks have concrete onix-core host configurations and a checked deployment path. Durable capability: reproducible native-host management that does not depend on a workstation-private flake or replace the existing disk layout. The onix-core operator owns machine policy and maintenance; spark-nixos owns reusable GB10 and Kindling modules. Repeatability evidence comes from pinned inputs, generated Clan configurations, realized systems, and recorded live observations, not task closure.

## Non-goals

No firmware writes, repartitioning, reinstall, reboot, kernel/driver migration, model conversion, DeepSeek checkpoint update, mesh-LLM migration, or adoption of unvalidated dispram/GPU-in-nspawn paths. Historical DGX/Devenv lifecycle work remains separate.
