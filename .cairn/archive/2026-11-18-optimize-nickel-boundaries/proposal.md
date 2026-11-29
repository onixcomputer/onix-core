## Why

The repository already uses Nickel for typed inventories, shared keymaps, theme generation and module schemas. The audit found that the central schema/role validators silently accept invalid descriptors: their subcontract applications live in unused lazy bindings. Descriptor schemas are then repeatedly evaluated across the Nix module boundary. Additional gaps let projected-away theme input mistakes, MIME keys, reusable profile inputs and declared-but-unrendered SSH fields escape the intended checks.

## What Changes

- Replace ineffective nested schema validation with native record/dictionary contracts and correctly composed dependent checks. Align integer/port predicates with the existing Nix option types.
- Consolidate module schemas into one contract-checked Nickel registry consumed by the Nix module loader, settings validators and service-module registry.
- Contract-check complete theme inputs, share derived colors and use Nickel wallpaper metadata as the single fetch-input source while retaining Nix derivations.
- Render all supported SSH host fields and validate/flatten grouped MIME associations in Nickel, rejecting malformed or duplicate keys.
- Tighten discrete fleet/profile values and syntax-sensitive generated-rule/repository inputs; attach campaign verification-route validation and check Grafana's Nickel/JSON export parity.
- Add focused data/consumer regression checks, preserve existing production exports/rendered semantics, and document which Nickel features are appropriate versus deliberately unnecessary.

## Impact

- Changes are configuration generation and validation only; no deployment, secret change or service restart.
- Valid current defaults and values remain unchanged. Invalid future input fails earlier; previously declared SSH overrides now reach the consumer.
- The XDG authoring structure remains grouped, while its public exported association record becomes flat and all consumers migrate together.
- Verification uses captured production exports, focused native/WASM and Nix-consumer checks, and representative system evaluation. The schema-boundary timing is measured separately without claiming system-wide performance gains.
