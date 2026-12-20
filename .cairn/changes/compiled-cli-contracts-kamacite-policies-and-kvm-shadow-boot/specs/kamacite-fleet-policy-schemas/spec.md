## ADDED Requirements

### Requirement: Fleet service and DAG policies are authored in Kamacite Nickel schemas
r[onix.kamacite.fleet_policy_nickel_schemas] `onix-core` MUST author the policy contracts for `mantle-fleet` (`onixos/services/mantle-fleet.ncl`), `mantle-daemon` (`onixos/services/mantle-daemon.ncl`), `onixos-gc` (`onixos/services/onixos-gc.ncl`), `onixos-converged` (`onixos/services/onixos-converged.ncl`), `fleet-rising-tide.ncl` (`onixos/dag/fleet-rising-tide.ncl`), `tern-remote` (`onixos/services/tern-remote.ncl`), and `onixos-rescue-iroh` (`onixos/services/onixos-rescue-iroh.ncl`) in Kamacite Nickel schemas under `onixos/contracts/kamacite/`. Every fleet host generation MUST validate against these Kamacite contracts during `nickel typecheck` / `nickel export` with zero uncontracted escape hatches or ad-hoc JSON digest literals.

#### Scenario: All seven fleet policy modules validate cleanly under Kamacite Nickel contracts
- GIVEN host inventories referencing `mantle-fleet`, `mantle-daemon`, `onixos-gc`, `onixos-converged`, `fleet-rising-tide.ncl`, `tern-remote`, and `onixos-rescue-iroh`
- WHEN `nickel typecheck` and `nickel export` evaluate each module against its Kamacite schema in `onixos/contracts/kamacite/`
- THEN evaluation MUST succeed with zero contract violations and emit typed policy outputs bound to their Kamacite schema identifiers.

#### Scenario: Invalid policy bounds or malformed digest fields fail Nickel contract evaluation
- GIVEN a negative fixture setting an invalid lease TTL, missing rescue-iroh anchor, or malformed `b3:b3:` / uppercase BLAKE3 digest in any of the seven fleet policy modules
- WHEN `nickel export` evaluates the fixture
- THEN Nickel MUST fail closed with a contract blame error naming the violating schema field before any derivation is built.

### Requirement: Kamacite fleet schemas project deterministically to #![no_std] Rust, Lean 4, and canonical Preserves v2
r[onix.kamacite.deterministic_rust_lean_preserves_projection] Each Kamacite Nickel fleet policy schema under `onixos/contracts/kamacite/` MUST project deterministically via the pinned Kamacite toolchain into: (1) `#![no_std]` Rust domain structs, (2) Lean 4 formal model definitions, and (3) `kamacite-preserves-packed-canonical-v2` canonical binary envelopes. Re-running projection across clean environments MUST produce byte-for-byte identical Rust, Lean 4, and Preserves outputs, and the Preserves BLAKE3 identity MUST match bit-for-bit with downstream Rust (`molten`/`mantle`/`onix`/`kiln`) and Steel Scheme (`aspen`) decoders.

#### Scenario: Deterministic multi-target projection produces identical outputs and Preserves v2 BLAKE3 digests
- GIVEN the seven Kamacite Nickel schemas in `onixos/contracts/kamacite/`
- WHEN the Kamacite projection check runs twice in isolated environments targeting `#![no_std]` Rust, Lean 4, and `kamacite-preserves-packed-canonical-v2`
- THEN both runs MUST emit byte-for-byte identical artifacts across all three targets
- AND the canonical Preserves BLAKE3 digests MUST match the golden cross-repo digest table shared with `aspen` and `kiln`.

#### Scenario: Schema construct unsupported by #![no_std] Rust, Lean 4, or Preserves v2 fails projection check
- GIVEN a negative schema fixture introducing a non-deterministic float, unbounded dynamic map key, or non-projectable Nickel closure into a Kamacite fleet policy contract
- WHEN the Kamacite projection check evaluates the fixture
- THEN projection MUST fail closed with a diagnostic identifying the non-projectable field before merge.
