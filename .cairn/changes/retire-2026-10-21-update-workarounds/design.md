# Design: Retire the 2026-10-21 update workarounds

## Context

Each workaround already sits next to a comment that explains its cause. The
causes live upstream (nixpkgs, llm-agents, onixpkgs, buildbot-nix,
`gcadapter-oc-kmod`), so each one ends on a different date.

## Decisions

### Decision: One open tracking change

**Choice:** Keep this change active with one task per workaround, and close
each task when its workaround is removed. Archive the change when every task
is closed.

**Rationale:** The list stays in one place that `cairn` already reports, and
each removal can land as its own small commit.

## Risks / Trade-offs

- A condition can hold without anyone noticing. Rechecking the list at the
  next flake update keeps the lag to one update cycle.

## Retirement evidence

### 2026-10-28: Dev-shell wrapper arguments

- The pinned clan-core and mics-skills packages now pass each wrapper argument
  separately. Removed `splitMakeWrapperArgs` and both applications from
  `flake-outputs/dev-env.nix`; retained Clan's WASM-capable Nix override.
- Evaluated the actual dev-shell packages before and after removal: `clan-cli`
  and `pexpect-cli` retained identical derivation paths, output paths, and
  wrapper arguments. `nix build --no-link --builders ''` realized both packages
  and their distribution outputs successfully.
- The resulting `clan machines list` enumerated all 15 inventory machines.
- With the host `PATH` empty, the resulting `pexpect-cli` resolved `pueue 4.0.4`,
  drove a real Python REPL, received `42` from `print(6 * 7)`, and exited cleanly.
- `nixfmt --check`, `deadnix --no-lambda-pattern-names --fail`, and `statix check`
  passed for `flake-outputs/dev-env.nix`. No permanent test was added: both
  production derivations are unchanged; the runtime checks used throwaway code.

### 2026-10-28: Hermes dependency relaxation

- The pinned llm-agents Hermes 0.22.5 recipe already relaxes `prompt_toolkit`
  and `markdown` on x86_64-linux, aarch64-linux, and aarch64-darwin. Removed
  the duplicate local additions in `modules/llm-agents/default.nix` and
  `modules/hermes-gateway/default.nix`, including the obsolete selector and
  base-package binding. Retained the Matrix encryption dependency override.
- Evaluated the actual britton-desktop CLI and encrypted gateway packages
  before and after removal. Only the duplicate relaxation entries disappeared;
  propagated dependencies, import checks, gateway arguments, and the Matrix
  settings hash were unchanged. Package store paths changed as expected.
- Built both selected x86_64-linux packages and their distribution outputs
  successfully, with the upstream build, runtime dependency, and import checks.
- Both resulting `hermes --version` commands reported 0.22.5, and the gateway
  command's help ran successfully. Both installed wheels accept prompt-toolkit
  3.0.53 and Markdown 3.10.3 without the local additions.
- The encrypted gateway's bundled Python imported `mautrix.crypto` and
  completed a real libolm Megolm encryption/decryption round trip. These were
  isolated local probes, not a live Matrix connection or a service restart.
- `nixfmt --check`, `deadnix --no-lambda-pattern-names --fail`, and `statix check`
  passed for both modified modules. The smoke probes used automatically removed
  temporary state; no permanent tests were added for duplicate build metadata.

### 2026-10-28: llama.cpp redundant patch reset

- Removed only the redundant `patches = [ ]` reset from the shared
  `llamacpp-rocm-rpc` override. Before/after evaluations for aspen2 and aspen3
  preserved the package derivations, output paths, patch lists, build flags,
  and remaining test bypass. The unchanged b9859 package built successfully;
  its `llama-server --version` ran locally.
- Kept `doCheck = false`: enabling the upstream checks reproduced a failed
  `test-download-model` download from huggingface.co, followed by dependent
  model-fixture cases reported as `Not Run`. These are fixture dependency
  failures, not missing test executables. The full retirement task stays open.
- Found a separate pre-existing command mismatch during runtime verification:
  both worker modules selected absent `llama-rpc-server`, while the package
  installs `ggml-rpc-server`. The `use-packaged-rpc-server-command` change
  migrates both callers without an alias and corrects the canonical specs.
  Both rendered worker commands started, and the packaged native client
  discovered each loopback RPC device. GPU inference and RDMA were not tested.
- `nixfmt --check`, `deadnix --no-lambda-pattern-names --fail`, and `statix check`
  passed for the shared overlay. The remaining test bypass now documents the
  model-fixture network dependency rather than the removed patch reset.

- Native Cairn proposal, design, and tasks gates passed for the
  [RPC command cutover](../../archive/2026-10-28-use-packaged-rpc-server-command/design.md);
  its spec deltas were merged before archiving. The retirement tasks gate and
  final repository validation also passed without issues.

### 2026-10-28: Remaining retirement conditions

No further workaround qualified for removal on the current inputs. Production
configuration, input revisions, and lock entries were left unchanged; no
additional retirement task was closed. The root nixpkgs revision is
`d3b13ad75cc492690728f9307e443dec9ef9a20e`.

- **Octet:** built the current nixpkgs `cargo-llvm-cov` 0.9.0 derivation with
  its normal checks enabled:
  `nix build --no-link --print-out-paths --builders '' /nix/store/c5c558jcnfk92plzbs6ypc0g945wr160-cargo-llvm-cov-0.9.0.drv^*`.
  The integration group reported 6 passed, 14 failed, 3 ignored, and 2 filtered
  out. The log contains fixture SIGSEGVs and LLVM 22.1.8 rejecting raw profile
  format 11 while expecting format 10. Retained `nixpkgs-octet`; Octet revision
  `2b48e6a659881ce3694fffacdaacb36eefb6b77d` still follows its existing
  `b6c8664de9b6cc07fe5666a29f91884ba81197c4` nixpkgs input.
- **ki-editor:** read the existing daemon build log for the exact current
  `typeshare` 1.13.4 derivation
  `/nix/store/q9ai29a7hcgxbmapp41xfn75wxzd35lr-typeshare-1.13.4.drv`.
  Its `write_types_for_anonymous_structs` doctest at
  `core/src/language/mod.rs:359` fails with `expected item after doc comment`.
  Did not rebuild that already-failed derivation to reconfirm the same error.
- **Herdr:** a read-only `patch --dry-run --batch --fuzz=0 -p1` probe against
  the pinned llm-agents Herdr 0.9.5 source rejects two hunks of onixpkgs'
  `static-plugin-registry.patch`. Retained the 0.9.3 input and Zig override.
- **Buildbot:** the pinned upstream `packages/buildbot-effects.nix` still
  passes `--prefix PATH : <bubblewrap-bin>` as one `makeWrapperArgs` entry.
  Retained the split-word override and both role imports.
- **gcadapter:** evaluated the unwrapped upstream package. Its install phase
  installs only `gcadapter_oc.ko`, its `postFixup` is empty, and its native
  inputs do not include kmodigest. Retained certificate generation and the
  shared helper required by evdi.
- **Cutter / iaito:** exercised the current Qt 6.12.0 `uic` directly on the
  pinned Cutter 2.5.0 and iaito 6.2.4 UI sources. Both
  `src/dialogs/XrefsDialog.ui` files fail with
  `Invalid class name: "AddressableItemList<>"`. Neither full GUI builds nor
  GUI activation were attempted. Kept both applications out of the dev tag.
- **MinIO:** nixpkgs still marks `minio-client-2025-08-13T08-35-41Z` abandoned
  and insecure. All five RustFS-provisioning modules still use
  `pkgs.minio-client`; retained their exact-version exemptions.
- **llama.cpp:** the model-fixture blocker recorded above still applies;
  the same network-dependent checks were not rerun in this pass.

- Native Cairn design and tasks gates and repository validation passed without
  issues after these blocker observations were recorded.

### 2026-10-28: Upstream gcadapter producer fix

- Fresh upstream lookups found no newer Buildbot or onixpkgs revision than
  this repository already locks. The nixpkgs-unstable channel has advanced to
  `58deea654ec5dd0644f31c840a07c29fa0592528` and includes the
  [gcadapter modules_install fix](https://github.com/NixOS/nixpkgs/commit/f4c50d90e481083a4677fbc13722a2cbebe9bc3b).
  Its producer uses Kbuild installation, stripping, and signing rather than
  copying the module directly.
- Realized the unwrapped upstream package
  `/nix/store/pgjyf9ckfvdj2w199bav8x8vr74xszxi-gcadapter-oc-kmod-unstable-2021-12-11`.
  It contains both `gcadapter_oc.ko.xz` and `gcadapter_oc.ko.cer` for kernel
  6.18.59. OpenSSL parsed the DER certificate with subject
  `CN=gcadapter_oc.ko`; this is an encoding check, not a certificate trust claim.
- Built native `pkgs.aggregateModules` with that unwrapped module and the
  matching kernel modules. It successfully generated
  `/nix/store/n65lb88wavw8zprsnl44kpm4splp01xn-kernel-modules`, exercising the
  real certificate aggregation consumer without our wrapper.
- Updating to the channel tip is not a gcadapter-only change: the source-tree
  comparison reports 1,644 changed/add/remove entries and the default kernel
  changes from 6.18.58 to 6.18.59. The standalone fix commit is based on an older
  tree with kernel 6.18.57 and would roll back other inputs; it is not a safe
  shortcut for updating this repository.
- The user approved the wider root nixpkgs update to
  `58deea654ec5dd0644f31c840a07c29fa0592528`, with no deployment or reboot.
  The cutover removes only gcadapter's wrapper application and retains the
  shared helper for evdi. Verification must cover the machine configurations,
  unchanged non-root input pins, and both affected hosts' native module trees.

### 2026-10-28: Approved gcadapter cutover

- Updated the root nixpkgs input from
  `d3b13ad75cc492690728f9307e443dec9ef9a20e` to
  `58deea654ec5dd0644f31c840a07c29fa0592528`. Compared all 345 lock nodes:
  only `nixpkgs_17` changed; the other 344 nodes are unchanged.
- Removed the gcadapter-specific helper import and wrapper application from
  `inventory/tags/udev-rules.nix`. Both actual consumers, `bonsai` and
  `britton-desktop`, select their native kernel package's unwrapped gcadapter
  derivation. Retained `lib/with-module-certificates.nix` and its evdi use in
  `machines/britton-desktop/configuration.nix` unchanged.
- Built both configured `system.modulesTree` outputs for kernel 6.18.59:
  Bonsai's
  `/nix/store/bjwma6k9gdvvrvqkw8j6fjxj3vg2wzl6-linux-6.18.59-modules`
  and the desktop's
  `/nix/store/ap6wszyqlpzc1jhhwcjckfx5mb2f564w-linux-6.18.59-modules`.
  The desktop build included its patched kernel, native gcadapter, Tenstorrent,
  ZFS, and the retained evdi certificate helper. Initial local-cache timeouts
  were bypassed with command-only public-cache overrides; no cache
  configuration was changed.
- Consumer smoke parsed each native gcadapter's 260-byte DER certificate,
  verified its inclusion in that host's aggregate `modules.cer`, resolved
  `gcadapter_oc` through the built module tree with `modinfo`, and checked
  vermagic `6.18.59 SMP preempt mod_unload`. The desktop's evdi module likewise
  resolved to its retained helper output and its 260-byte certificate was
  present in the aggregate. These are encoding, aggregation, and lookup
  checks, not certificate trust or boot claims.
- `nixfmt`, `deadnix --no-lambda-pattern-names --fail`, and `statix check`
  passed for the changed inventory tag. Runtime checks used throwaway code;
  no permanent wiring test was added.
- Broader fleet evaluation exposed six pre-existing initrd assertion failures:
  `chv-dev1`, `chv-dev2`, and `chv-dev3` still define
  `boot.initrd.systemd.enable`; the three native Spark machines additionally
  use `boot.initrd.postMountCommands` for their root mount. Both removal rules
  are identical in the old and new nixpkgs initrd modules. Guest settings and
  Spark's root-mount implementation remain unchanged; no assertions were
  suppressed and no root-mount migration was attempted in this cutover.
- No deployment, reboot, or kernel-module loading was performed.

