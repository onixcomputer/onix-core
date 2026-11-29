# Nickel Configuration Specification

## Purpose

Keep Nickel responsible for checked configuration data, pure generators and input contracts where they improve correctness or reuse, while Nix keeps derivations, option precedence and runtime integrity checks.

## Requirements

### Requirement: Nickel features have an explicit responsibility boundary

r[onix.nickel.feature_fit] Nickel MUST own pure configuration data, reusable pure generators and input contracts where they improve correctness or reuse. Nix MUST retain derivations, NixOS/Home Manager option precedence and runtime integrity checks. Feature selection MUST be justified by observed repository needs rather than maximizing language constructs.

#### Scenario: Feature-fit audit is completed

- GIVEN the core inventory, module-schema, home-profile and specialized profile families
- WHEN Nickel use is optimized
- THEN observed gaps and good existing patterns are documented
- AND deliberately unused features and their tradeoffs are stated
- AND no production machine is deployed

### Requirement: Module descriptors are actually contract checked

r[onix.nickel.schema_contracts] Native record/dictionary contracts MUST check schema roles and descriptor metadata, dependent enum/default constraints MUST execute, and integer/port predicates MUST match the existing Nix option semantics. Invalid descriptors MUST NOT pass through unused lazy subcontract applications.

#### Scenario: Invalid schema is exported

- GIVEN an unknown descriptor type, invalid default, misspelled metadata or fractional integer/port value
- WHEN the schema is consumed or exported
- THEN Nickel rejects the malformed input with a contract error
- AND valid existing metadata remains unchanged

### Requirement: One registry owns module-schema evaluation

r[onix.nickel.schema_registry] One contract-checked Nickel registry MUST supply module schemas to the Nix loader and service-settings validation. Module names MUST derive from that registry, and a focused check MUST retain consistency with the actual Nix module definitions.

#### Scenario: Module schemas cross into Nix

- GIVEN the schema registry
- WHEN Nix consumes module schemas
- THEN they cross the WASM boundary as one shared export rather than independent per-module exports
- AND native and WASM results agree

### Requirement: Theme inputs and fetch metadata have a checked source

r[onix.nickel.theme_boundary] Theme generators MUST validate their complete input shape before projection, preserve supported overrides/defaults, reuse shared derived colors and provide the sole wallpaper URL/hash metadata consumed at the Nix fetch boundary.

#### Scenario: Theme overrides are supplied

- GIVEN a valid custom override or an unknown/malformed override field
- WHEN the theme is generated
- THEN valid overrides affect the intended generated output
- AND unknown/malformed overrides fail instead of being ignored
- AND existing theme values and wallpaper identities remain unchanged

### Requirement: Home configuration contracts reach consumers

r[onix.nickel.home_boundaries] Supported optional SSH host fields MUST reach rendered Home Manager settings, including explicit false values. Grouped MIME associations MUST be validated and flattened in Nickel, rejecting malformed or duplicate keys before Nix consumes them.

#### Scenario: Home configuration is generated

- GIVEN current production data and valid host-specific overrides
- WHEN Nickel and the Nix adapters generate home configuration
- THEN existing effective settings remain unchanged
- AND host overrides are preserved
- AND malformed or duplicate MIME keys are rejected

### Requirement: Reusable fleet/profile inputs enforce their assumed grammar

r[onix.nickel.fleet_profiles] Discrete numeric fields MUST reject fractions while genuine fractional knobs remain valid. Syntax-sensitive udev/repository inputs and campaign verification routes MUST be checked at their Nickel boundary. Grafana's JSON manifest MUST agree with its Nickel source without removing downstream integrity checks.

#### Scenario: Invalid reusable input is provided

- GIVEN a fractional discrete value, unsafe rendered fragment, invalid repository identifier or malformed verification route
- WHEN the Nickel constructor or inventory is consumed
- THEN the input is rejected before unsafe or ambiguous configuration is emitted
- AND valid existing exports and independent Nix/runtime checks are preserved

### Requirement: Optimization is proven against current consumers

r[onix.nickel.verification] Changes MUST have focused semantic regression checks, preserved production export/consumer semantics, native-WASM parity and observed Nix-consumer evidence. Performance claims MUST identify the measured workload and MUST NOT imply unmeasured system-wide gains.

#### Scenario: Verification completes

- GIVEN captured production baselines and the implemented changes
- WHEN focused verification is run after integration
- THEN changed boundaries accept valid data and reject their plausible failure cases
- AND representative Nix consumers evaluate successfully
- AND exact results, environmental blockers and non-claims are retained in Cairn
