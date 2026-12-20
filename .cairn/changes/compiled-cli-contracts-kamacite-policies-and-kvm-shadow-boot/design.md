## Context

`onix-core` defines the declarative OnixOS host fleet under `onixos/services/*.ncl`, `onixos/dag/*.ncl`, and `onixos/host/*-inventory.ncl`, and already gates full multi-node distributed cohorts via `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` (`gate-onixos-fleet-in-chaoscontrol`). However, commit `d528a558` demonstrated how easily three distinct drift bugs slip past current static checks:

1. **Nickel-only policy definitions without cross-language projection:** `mantle-fleet.ncl`, `mantle-daemon.ncl`, `onixos-gc.ncl`, `onixos-converged.ncl`, `fleet-rising-tide.ncl`, `tern-remote.ncl`, and `onixos-rescue-iroh.ncl` carry ad-hoc schema definitions that do not project to `#![no_std]` Rust, Lean 4, or canonical Preserves (`kamacite-preserves-packed-canonical-v2`).
2. **Unchecked `ExecStart` and `.nu` script invocations:** Systemd `ExecStart` lines and embedded Nushell wrappers (`/etc/kiln/mantle-rustc-wrapper.nu`, `/etc/onix/bin/onixos-mantle-gc.nu`) are free-form strings; calling a nonexistent binary (`mantled`), passing removed/invented flags (`--manifest`, `--plan-id`), or passing malformed `b3:` digests compiles cleanly in Nickel and fails only on a live machine.
3. **Gap between unit assertions and full multi-node cohort exploration:** Full 3-node `chaoscontrol-explore` campaigns are thorough but too heavy to catch single-host boot/wrapper regressions on every PR unless complemented by a fast 30-second single-node KVM shadow boot on `aspen2` exercising real `cargo build` through `/etc/kiln/mantle-rustc-wrapper.nu` and real `onixos-mantle-gc.nu` dry-runs against `molten mantle-coord`.

## Decisions

### Decision: Author all 7 fleet policy contracts in Kamacite Nickel schemas with deterministic `#![no_std]` Rust, Lean 4, and Preserves v2 projection

**Choice:** Express the policy contracts for `mantle-fleet`, `mantle-daemon`, `onixos-gc`, `onixos-converged`, `fleet-rising-tide.ncl`, `tern-remote`, and `onixos-rescue-iroh` as Kamacite Nickel schemas under `onixos/contracts/kamacite/` and bind the corresponding `onixos/services/*.ncl` and `onixos/dag/fleet-rising-tide.ncl` modules to those contracts. Run Kamacite projection checks in CI to verify deterministic emission of `#![no_std]` Rust structs, Lean 4 theorem/model stubs, and `kamacite-preserves-packed-canonical-v2` envelopes.

**Rationale:** Defining policy once in Kamacite Nickel and projecting deterministically to Rust, Lean 4, and canonical Preserves v2 guarantees that policy configuration serialized on an OnixOS host hashes to the exact same BLAKE3 digest in `molten`, `mantle`, `onix`, `kiln`, and Aspen Steel Scheme actors, eliminating format drift and duplicate schema maintenance.

### Decision: Parse and typecheck every systemd `ExecStart*` and `.nu` script invocation against locked cross-repo CLI/JSON contracts at build time

**Choice:** Maintain BLAKE3-pinned locked CLI & JSON/Preserves contract manifests (`onixos/contracts/cli/{mantle,molten,onix,kiln-fleet}-cli-contract.v1.json`) exported from upstream repositories. Add a build-time verifier (invoked during `onixos/tests.ncl` / `nix flake check`) that extracts all command invocations from systemd unit `ExecStart*` fields and generated `.nu` scripts (using Nushell AST inspection rather than brittle regexes) and validates binary names, subcommand paths, flag names/arities, JSON field references, and `b3:` digest literal formats against the pinned manifests.

**Rationale:** Validating parsed `ExecStart*` tokens and Nushell AST external calls against the compiled CLI manifests of `mantle`, `molten`, `onix`, and `kiln-fleet` catches nonexistent executables (`mantled`), invented flags (`--manifest`, `--plan-id`), and `b3:` digest mismatches at build/eval time with zero host deploys.

### Decision: Enforce a fast 30-second `chaoscontrol` KVM shadow boot merge gate on `aspen2`

**Choice:** Add a mandatory merge-gate workflow (`workflows/onixos-shadow-boot-aspen2.ncl`, referenced by `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` and Kiln merge-train policy) that boots the candidate OnixOS generation inside `chaoscontrol` KVM on `aspen2` within a strict 30-second budget and runs three live guest probes:
1. Systemd unit health gate: `FAILED_UNITS=0` after multi-user target settle.
2. Compiler wrapper probe: real `cargo build` of a minimal workspace crate with `RUSTC_WRAPPER=/etc/kiln/mantle-rustc-wrapper.nu` verifying exit 0 (zero `ELOOP` symlink loops, zero exit-70 policy/wrapper failures) and valid wrapper behavior both with and without an active cache socket.
3. GC coordination probe: real `onixos-mantle-gc.nu --dry-run` talking to a booted `molten mantle-coord` instance, verifying canonical Preserves lease/fence negotiation and clean exit 0.

**Rationale:** A 30-second KVM shadow boot on `aspen2` is fast enough to block every `onix-core` merge while executing the real systemd unit graph, real `/etc/kiln/mantle-rustc-wrapper.nu` symlink/exec path, and real `onixos-mantle-gc.nu` <-> `molten mantle-coord` IPC that static string checks cannot exercise.

## Risks / Trade-offs

- **Upstream CLI contract pin churn:** Updating a flag in `mantle`, `molten`, `onix`, or `kiln-fleet` requires refreshing its pinned `*-cli-contract.v1.json` in `onix-core`. Mitigation: each upstream repo exports its contract deterministically (`<bin> contract export --format json --check`) and `onix-core` verifies the contract hash matches the pinned flake input revision, making updates mechanical and auditable.
- **30-second KVM boot budget sensitivity on `aspen2`:** Cold disk/Nix store overhead could push shadow boot past 30s if the probe crate builds heavy dependencies. Mitigation: pre-stage a zero-external-dependency fixture Rust crate in the guest image and use KVM snapshot/pre-warmed kernel+initrd boot on `aspen2`, reporting stage timings in the shadow-boot receipt so budget regressions are immediately visible.
- **Nushell AST extraction edge cases:** Dynamic command construction (`^$cmd ...$args`) cannot be statically resolved to a single manifest entry. Mitigation: forbid dynamic binary dispatch for fleet binaries (`mantle`, `molten`, `onix`, `kiln-fleet`) inside managed `.nu` scripts except via explicitly whitelisted wrapper indirections (such as `mantle-rustc-wrapper.nu`'s `RUSTC_WRAPPER` exec target) verified by the KVM shadow boot probe.
