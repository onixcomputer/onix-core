## Phase 1: Establish the actual platform

- [x] [serial] Inventory the live GZ302EAC and distinguish detected, functionally queried, absent optional and physically unverified features. r[onix.aspen3.hardware.evidence]
- [x] [serial] Diagnose inherited graphics overrides, unsupported platform quirks, quota/GC mismatch, camera identity and incomplete LE-audio prerequisites. r[onix.aspen3.hardware.platform] r[onix.aspen3.hardware.graphics] r[onix.aspen3.hardware.peripherals]

## Phase 2: Apply machine-scoped repairs

- [x] [serial] Replace unrelated-model platform quirks while retaining AMD, ASUS, sensor, KVM and existing remote-operation behavior. r[onix.aspen3.hardware.platform]
- [x] [serial] Restore native graphics discovery, stable IR device naming, complete existing LE-audio prerequisites, and quota-sized Nix/diagnostic support. r[onix.aspen3.hardware.graphics] r[onix.aspen3.hardware.peripherals] r[onix.aspen3.hardware.storage]
- [x] [serial] Repair cover palm-rejection classification, approved brightness permissions, dock-independent tablet-brightness routing and keyboard illumination; obtain physical confirmation of input, lighting and brightness. r[onix.aspen3.hardware.inputs]

## Phase 3: Verify actual behavior

- [x] [serial] Run integrated focused NixOS checks and non-destructive storage/feature verification; record exact blockers rather than fabricated success. r[onix.aspen3.hardware.evidence] r[onix.aspen3.hardware.storage]
  All twelve assertions against the genuine full Aspen3 flake configuration passed after the real Wasm dependency built. The non-destructive SMART query passed while the observed USB transport errors remain explicit. This does not claim a complete system-generation build or activation.
- [x] [serial] Coordinate approved physical checks and any activation; distinguish missing peripherals/runtime and boot-dependent checks from observed failures. r[onix.aspen3.hardware.evidence]
  Cover input, touch, rotation, volume keys, repaired brightness keys, keyboard lighting and native IR flashing were physically confirmed. Microphone sample receipt passed; speaker hearing, pen, SD, headset/eGPU, NPU userspace and boot/resume checks remain explicit limits. No full activation was authorized or performed.
- [x] [serial] Run native Cairn gates/validation and retain sanitized feature evidence. r[onix.aspen3.hardware.evidence]
  Proposal/design/tasks gates and installed native validation passed against the canonical policy. Canonical Nix-launched validation timed out at150seconds; no success is claimed for that launcher.
