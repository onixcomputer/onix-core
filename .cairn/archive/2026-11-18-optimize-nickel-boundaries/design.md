## Context

Nickel 1.18.0 is available natively. Nix evaluates Nickel through the preinitialized `builtins.wasm` plugin. Existing good patterns include field contracts/defaults, enum constraints, dictionary-shaped host overrides, composable pure generators and shared machine metadata evaluation. Nix owns packages, module priorities and runtime checks.

Direct export probes demonstrated that `lib/schema-contracts.ncl` accepts both an unknown descriptor type and a string default for a boolean through `Schema`/`RoleSchema`. The implementations compute unused `std.contract.apply` bindings, which are never forced; they also omit the label required by that API. A baseline captured all 49 module schemas plus machine/user/service inventories, all five theme exports, SSH/XDG data, and DGX/builder/udev/Grafana data. No production numeric schema default is fractional. Current Nix `number` and `port` option types already require integers.

## Decisions

1. Use native dictionary contracts for nested schema shape, a closed descriptor metadata record and a correctly composed dependent contract for enum/default consistency. Static typing is useful for small reusable predicate helpers; it is not a substitute for boundary contracts.
2. Keep descriptor metadata as data because Nix must inspect types, descriptions and defaults to build options. Do not replace the Nix option system with Nickel merge priorities.
3. Share one contract-checked module-schema registry instead of one WASM evaluation per module. Derive module names/settings validators from that source and retain the registry-to-Nix module consistency check. Preserve the already shared machine-definition boundary.
4. Reject ignored theme input fields before projection. Reuse derived colors and wallpaper URL/hash data without moving GTK packages, fetch derivations or host detection into Nickel. Preserve flattened theme inputs where existing renderers avoid WASM stack limits.
5. Keep MIME groups as the authoring interface but validate and flatten them before export; migrate Nix consumers without compatibility aliases. Preserve optional SSH values, including explicit false, through rendering.
6. Tighten only discrete fleet/profile fields, not genuinely fractional values such as builder speed factors. Syntax-sensitive values must satisfy the grammar their renderers assume. Retain independent Nix/runtime integrity and safety checks.
7. Do not add Nickel package management alongside the existing flake lock, opaque Nix objects to data schemas, hidden fields where no metadata leak exists, or general deep-forcing machinery that defeats useful laziness. Native export/contract composition should force the actual consumed data.

## Verification Plan

- Compare native production exports to the captured baseline. For the intentional XDG shape change, compare flattened consumer semantics rather than source layout.
- Prove schema/default/enum/metadata, malformed MIME/duplicates, host SSH overrides, theme overrides, discrete numeric and unsafe-rendering inputs with focused regression checks.
- Compare registry export through native Nickel and the actual WASM boundary; measure the same all-schema export workload before/after consolidation.
- Build only the relevant check derivations after all edits; evaluate representative NixOS configuration and actual Home Manager settings affected by these boundaries.
- Run Cairn gates and validation, retain exact evidence and non-claims, merge specifications and archive only after completing acceptance criteria.

## Audit Coverage

The central review covers schema contracts/metadata, module registry, settings validation, core machine/user/service inventories, WASM and Nix adapters. Independent reviews cover the theme/home profile families, specialized fleet inventories and Kiln/Grafana/guard profiles. Findings and disposition will be retained with verification evidence; no claim is made to have exhaustively proven arbitrary future input or every upstream Nickel feature.

## Audit findings and feature fit

| Area | Observed issue or good pattern | Disposition |
| --- | --- | --- |
| Descriptor contracts | Unused lazy subcontract bindings accepted unknown types and invalid defaults. | Native nested dictionary contracts and a label-aware dependent descriptor contract; closed metadata catches misspellings. |
| Schema evaluation | Nix loaded individual module schemas and maintained a separate service schema/name list. | One shared checked registry; derive module names and settings validators from it. |
| Numeric semantics | Nickel accepted fractions where Nix requires integers; an existing `nullable_number` descriptor had no central implementation. | Match integer/port/nullable-integer option semantics; preserve genuinely fractional builder speeds and profile coordinates. |
| Themes | Input projection ignored unknown override names; wallpaper URL/hash data was duplicated in Nix. | Closed supported input records, shared derived colors and one Nickel metadata source for Nix fetches. Keep lazy per-theme data and Nix packages. |
| SSH | Three declared optional host fields were dropped by the renderer. | Render all supported fields and test actual Home Manager option resolution, including false values. |
| MIME | The key contract was unused and Nix flattening could silently overwrite duplicates. | Validate grouped keys/uniqueness and flatten in Nickel; mark authoring groups `not_exported` rather than exporting two representations. |
| Fleet/profile grammar | Discrete numeric predicates accepted fractions; udev text and reusable workflow repository arguments were insufficiently constrained. | Tighten the existing contracts to the grammar assumed by their consumers; retain downstream Nix validation. |
| Campaign routes | The route contract was defined but not attached to inputs. | Attach it and guard route value types before regex use. |
| Grafana manifest | Typed Nickel source was not checked against the JSON consumed by packaging. | Compare semantic exports, preserving duplicate/version and actual file-content hash checks. |
| Negative fixtures | The DGX alias fixture failed on two conflicting `force` definitions and the DGX disk fixture on a stale backend unit. Two Kiln canary handler fixtures wrote bare `{ host_uid, … }` fields, which declare fields without values. All four were rejected before reaching the contract under test. | Override only the field under test (from the valid fixture where one exists) and bind values explicitly. All 41 negative fixtures now fail at their named contract; controls with valid values export. |

Use native contract composition rather than attaching a validator to a contract
value itself. Merge priorities remain useful for explicitly replacing fixture
arrays/records; rejected fixtures must reach the intended contract, not fail due
to an unrelated merge conflict or a lost relative import in the Nix store.

The reusable nullable predicate combinator has a static function type. Predicates
that inspect `Dyn` stay dynamic: Nickel's typechecker does not refine `Dyn` into
`Number` after a runtime `std.is_number` guard. Adding misleading static
annotations there would complicate the boundary without improving its contract.
Similarly, user settings owned by upstream modules remain extensible rather than
duplicating all upstream Nix schemas in Nickel.

No new language construct is adopted merely for coverage. Parametric types,
Nickel package management, custom merge frameworks, opaque Nix handles, or global
deep forcing are not justified for these data interfaces. Existing dictionary
contracts, enum constraints, default-priority merges, pure generators and the
shared machine-inventory cache are retained.

## Observed performance boundary

The paired all-schema workload exported the same 49 schemas from the same frozen
source through separate WASM calls and the shared checked registry. Wall times
were 4.658 seconds and 4.774 seconds respectively, including flake resolution.
This single pair does not demonstrate a speedup. Keep consolidation for its
checked schema boundary and removal of duplicated registry ownership, not as a
claim of faster system evaluation. No full-system performance claim is made.

Focused DGX verification exposed direct renderers with incomplete duplicated
defaults and a llama.cpp call missing its required `config` argument; evaluating
the check at HEAD stops at that missing argument. The adapter now takes service
defaults from the same checked registry and forwards the real NixOS
configuration. Public-model rendering omits the Clan-only token generator
entirely; the gated Aspen1 generator still evaluates with root-only secret mode.
No requirement is stubbed or defaulted away.

The `dgx-machine-inventory` check still fails, on a NixOS assertion this change
does not touch: the DGX module requires `lib.versionAtLeast pkgs.llama-cpp.version
"10133"`, but nixpkgs now packages upstream semantic versions (0.6.0 at HEAD's
lock, 0.9.0 in this tree), which sort below that build number. The production
DGX inventory is empty, so only the local-backend fixture machines hit it.
Evaluated one by one, 24 of the check's 26 adapter assertions pass. The two that
fail are the fixture toplevel and the all-assertions condition, and both fail
only on that version assertion. The check's Nickel steps were run directly
against the same sources and pass. Choosing a semantic-version minimum is a DGX
serving decision and is left out of this change.

The campaign constructor exports its actual `Inputs` contract alongside
`generate`, and every constructor caller selects `generate`. Route fixtures
exercise that real input boundary without fake owner `Profile`/`RoleProgram`
contracts or unrelated cohort/runtime setup.
