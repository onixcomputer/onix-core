## Context

The reported NixOS assertions identify the shared initrd SSH module's `systemd.enable = true` and the greeter tag's `initrd.verbose = false`. These definitions no longer configure a runtime behavior. The current nixpkgs requires a systemd initrd. The COSMIC tag has the same obsolete verbosity definition despite having no current inventory consumers.

The shared machine metadata identifies six affected machines: aspen1, aspen2, aspen3, bonsai, britton-desktop, and britton-fw. Language-server reference queries found no references to the three removed definitions; available code actions do not provide an obsolete-option removal fix.

## Decisions

### 1. Delete unsupported selectors without replacement

Remove only the obsolete definitions and the shared SSH module's stale prerequisite comment. Preserve the supported systemd initrd settings, SSH listener on port 2222, generated host keys, root authorized keys, and initrd networking.

### 2. Preserve quiet graphical boot

Retain the existing Plymouth, console log level, and kernel-parameter declarations in greeter and COSMIC. Do not replace the removed scripted-stage verbosity option with another setting or change the priority of the existing defaults.

### 3. Do not silently migrate native Spark root mounting

`inventory/tags/kindling-spark/native-root.nix` disables the systemd initrd and uses `postMountCommands` to bind an independent NixOS root inside the DGX filesystem. Deleting that selector alone would not implement its root-mount migration. It is outside this desktop repair and remains unchanged.

## Verification Plan

- Treat the user's assertion output as the failing-before evidence; do not rerun it before editing.
- Evaluate the desktop toplevel and post-change assertions for all six tag consumers. Inspect the resulting SSH and quiet-boot settings.
- Exercise the COSMIC tag in an isolated real NixOS module evaluation because no current machine has that tag.
- Run native Cairn validation and gates, then retry `clan m u britton-desktop` and record the actual outcome. No reboot or assertion suppression is part of this repair.

## Verification Results

- All six shared-tag consumers evaluated with `failedAssertions = []`: aspen1, aspen2, aspen3, bonsai, britton-desktop, and britton-fw.
- Initrd networking and SSH remain enabled on aspen1, aspen2, and britton-desktop, with port 2222, their per-machine generated host-key paths, and authorized keys equal to the configured root keys.
- All four greeter consumers retain Plymouth and effective `splash` and `loglevel=0` kernel parameters. The isolated real NixOS COSMIC configuration likewise has no failed assertions, enables COSMIC and its greeter, and retains Plymouth, `splash`, and `loglevel=0`.
- The tag-declared `quiet` and systemd/udev flags are existing `mkDefault` values and are not present in the evaluated final parameter lists. This repair leaves that existing priority behavior unchanged rather than adding a quiet-boot policy change.
- Desktop toplevel evaluation passed the removed-option assertions, then stopped on the separate missing `inputs.noctalia-plugins.packages.x86_64-linux.nostr-chatd` attribute used at `inventory/home-profiles/brittonr/noctalia/plugins.nix:29`. That package input and profile are unchanged.
- Canonical Cairn validation passed: 38 changes, 77 specs validated, and no issues. Proposal, design, and initial tasks gates passed.
- `clan m u britton-desktop` passed the reported removed-initrd-option assertions, then exited 1 on the same missing `nostr-chatd` package attribute. No system activation or reboot occurred. The initrd repair is complete; the Noctalia package input remains a separate deployment blocker.

## Closeout

Archived on 2026-10-28 after accepting both requirements and their scenarios in `.cairn/specs/clan-deployment/spec.md`. The native archive command preserved the package; its epoch-dated directory was renamed to the actual archive date. No current documentation links named the old active-change path.

The separate Noctalia package blocker remains recorded above. Closeout accepts the completed initrd compatibility repair and its verification; it does not claim a successful full-system deployment. The repository quickstart now documents the native closeout steps.

