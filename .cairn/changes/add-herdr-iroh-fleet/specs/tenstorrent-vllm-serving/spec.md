# Tenstorrent Serving Build Reproduction Specification Delta

## ADDED Requirements

### Requirement: Preserve the admitted Qwen derivation during full-system repair r[onix.herdr_iroh.build_repair.qwen]

The operator-approved full-system build repair MUST select a published
Tenstorrent source revision that reproduces the already admitted Qwen package
`/nix/store/aj5wfbg0slndcp7szj9h9jggqczli77c-qwen38-0.1.0` against the existing
admitted Nixpkgs pin. The package admission assertion MUST remain enforced.
The repair MUST NOT replace the assertion, hardcode a store-path package in
place of a derivation, change the admitted model/runtime policy, or trigger a
new model admission campaign. Existing serving-process continuity MUST be
checked when activating the Herdr relay.

#### Scenario: The selected source was stale

- GIVEN the old Tenstorrent source selects TT-Metal 0.77 and a different Qwen derivation
- WHEN the published source is updated to `5ed5e90cdd265443fa2f9b73e4ce46aeaa71837a`
- THEN the Qwen package MUST reproduce the admitted output and derivation
- AND the existing admission assertion MUST remain unchanged and pass
- AND other build blockers MUST be repaired at their cause rather than bypassed
