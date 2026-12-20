## ADDED Requirements

### Requirement: onix-core merges are gated on a 30-second chaoscontrol KVM shadow boot on aspen2 with FAILED_UNITS=0
r[onix.shadow_boot.aspen2_30s_kvm_merge_gate] `onix-core` MUST gate candidate merges on a deterministic 30-second `chaoscontrol` KVM shadow boot executed on `aspen2` (`workflows/onixos-shadow-boot-aspen2.ncl`, integrated with `workflows/fleet-k8s-100x/chaoscontrol-fleet-gate.ncl` and merge-train CI). The shadow boot MUST boot the candidate OnixOS generation, reach multi-user steady state within the 30-second budget, assert `FAILED_UNITS=0` (zero failed systemd units), and emit a BLAKE3-pinned shadow-boot verification receipt (or a shrunk `kiln.failure-trace.v1` failure artifact on violation).

#### Scenario: Healthy candidate OnixOS generation passes the 30-second aspen2 KVM shadow boot gate
- GIVEN a candidate `onix-core` commit whose OnixOS generation passes Kamacite policy projection and build-time CLI/JSON contract checks
- WHEN the `chaoscontrol` KVM shadow boot runs on `aspen2`
- THEN the guest MUST boot to steady state within 30 seconds with `FAILED_UNITS=0`
- AND the gate MUST emit a canonical shadow-boot pass receipt bound to the generation BLAKE3 digest and wall-clock boot timing.

#### Scenario: Any failed systemd unit or boot timeout beyond 30 seconds blocks merge fail-closed
- GIVEN a candidate generation containing a misconfigured unit that enters systemd `failed` state or stalls boot past the 30-second budget
- WHEN the `chaoscontrol` KVM shadow boot runs on `aspen2`
- THEN the merge gate MUST fail closed (`FAILED_UNITS > 0` or timeout violation), block merge promotion, and capture systemd journal diagnostics plus a `kiln.failure-trace.v1` replay artifact.

### Requirement: KVM shadow boot exercises real cargo build via mantle-rustc-wrapper.nu and real onixos-mantle-gc.nu dry-run against molten mantle-coord
r[onix.shadow_boot.rustc_wrapper_and_mantle_gc_live_probes] Inside the 30-second `aspen2` `chaoscontrol` KVM shadow boot, the guest verification harness MUST execute two mandatory live functional probes: (1) a real `cargo build` of an offline fixture crate routed through `RUSTC_WRAPPER=/etc/kiln/mantle-rustc-wrapper.nu` verifying exit 0 with zero `ELOOP` symlink-loop errors and zero exit-70 wrapper/policy failures (including verifying symlinked `/run/current-system/sw/bin/mantle-rustc-wrapper` and policy paths), and (2) a real `/etc/onix/bin/onixos-mantle-gc.nu --dry-run` invocation against a live `molten mantle-coord` service inside the guest verifying canonical Preserves lease/fence handshake and clean exit 0.

#### Scenario: Live rustc-wrapper cargo build and mantle-gc dry-run pass inside the aspen2 shadow-boot VM
- GIVEN a booted candidate OnixOS VM on `aspen2` with `/etc/kiln/mantle-rustc-wrapper.nu`, `/etc/onix/bin/onixos-mantle-gc.nu`, and `molten mantle-coord` active
- WHEN the shadow-boot harness runs `cargo build` with `RUSTC_WRAPPER=/etc/kiln/mantle-rustc-wrapper.nu` on the fixture crate AND executes `onixos-mantle-gc.nu --dry-run` against `molten mantle-coord`
- THEN both probes MUST exit 0 with zero `ELOOP`, zero exit-70 wrapper errors, and valid canonical Preserves GC dry-run receipt output.

#### Scenario: Symlink ELOOP / exit-70 rustc-wrapper regression or mantle-coord protocol mismatch fails the shadow-boot gate
- GIVEN a negative regression fixture introducing an unexpanded symlink loop (`ELOOP` / exit 70) into `/etc/kiln/mantle-rustc-wrapper.nu` or an incompatible flag/digest format into `onixos-mantle-gc.nu`
- WHEN the `aspen2` `chaoscontrol` KVM shadow boot executes the live probes
- THEN the failing probe MUST return non-zero, fail the merge gate immediately, and record the exact stderr transcript in the shadow-boot failure receipt.
