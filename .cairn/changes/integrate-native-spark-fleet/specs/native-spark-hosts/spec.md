# Native Spark hosts Specification Delta

## ADDED Requirements

### Requirement: Ordinary fleet inventory r[onix.spark.native.inventory]

onix-core MUST expose spark-e442, spark-6d1b, and spark-a0a0 as concrete aarch64-linux Clan machines from the canonical Nickel machine inventory, separate from the DGX/Devenv installation inventory.

#### Scenario: Operator selects a running Spark

- GIVEN the admitted machine inventory
- WHEN the operator selects any of the three Sparks through the normal fleet interface
- THEN the selected host has a complete NixOS configuration and a non-root SSH deployment target.

### Requirement: Validated native host preservation r[onix.spark.native.preservation]

The integration MUST preserve the validated signed Canonical kernel 6.17.0-1029-nvidia and NVIDIA 580.173.02 cohort, the persistent 2200 MHz graphics/SM clock ceiling, the existing native-root disk layout, model storage, fabric routes, and DGX OS boot fallback. It MUST NOT repartition, reinstall, write EFI variables or firmware, or depend durably on a workstation-private configuration or source store path.

#### Scenario: Host configuration is rebuilt

- GIVEN a running native Spark with the retained DGX OS filesystem
- WHEN its onix-core configuration is realized and activated
- THEN the validated cohort and the box-specific native-root/fabric identity remain selected
- AND the managed GRUB hook leaves the boot default and EFI authority unchanged.

### Requirement: Existing operator and secret access r[onix.spark.native.access]

The integration MUST preserve the existing brittonr identity and SSH/sudo access with root SSH disabled. The mentat key MUST remain outside the Nix store and source repository, referenced from its existing on-disk location.

#### Scenario: Clan manages an existing Spark

- GIVEN the existing operator key and passwordless sudo access
- WHEN a configuration is deployed
- THEN the operator can still manage the machine without permitting root SSH or embedding runtime secret bytes.

### Requirement: Repeatable guarded deployment r[onix.spark.native.deployment]

The repository MUST provide a complete pinned build and supported deployment path for all three hosts. Deployment MUST NOT reboot a box or restart its model/mentat processes merely to change configuration ownership, and verification MUST distinguish evaluation/build observations from runtime evidence.

#### Scenario: Native ownership changes

- GIVEN realized configurations and a reviewed activation preview
- WHEN the operator deploys the onix-core configurations
- THEN the selected running systems match those configurations
- AND the boot identities and protected model/mentat processes remain unchanged.

### Requirement: Real serving evidence r[onix.spark.native.serving]

Acceptance MUST record before/after host identity, protected process continuity, fabric peer observations, GPU clock observations under inference load, and a correct real DeepSeek completion. A running container or model listing alone MUST NOT establish inference readiness.

#### Scenario: The integrated cluster serves a request

- GIVEN all three integrated hosts and their existing DeepSeek ranks
- WHEN a bounded deterministic request exercises the real API
- THEN the completion is correct and the observed GPU SM clocks do not exceed 2200 MHz
- AND the evidence identifies the selected configurations and preserves non-claim boundaries.
