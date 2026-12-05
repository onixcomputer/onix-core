## Context

Measured on generation 151 with a 24MP JPEG, five rotations for pack/restore and three for the pair, the launchers' own flags:

| path | plain | floor 1024 |
|---|---|---|
| pack | 0.318 s / 0.963 s CPU | 0.232 / 0.500 |
| restore | 0.184 / 0.553 | 0.122 / 0.365 |
| pair pack | 0.316 / 1.316 | 0.233 / 0.948 |

Archive sizes, pair outputs and restored JPEGs matched exactly.

## Decision

Clamp all three paths; the JXL tools are pinned to a bank but were running below top frequency.

## Gates

- Pack and pair outputs byte-identical; restore reproduces the source JPEG byte-for-byte.
- Pack wall ≤0.92× and CPU ≤0.85×; restore wall ≤0.80× and CPU ≤0.75×; pair wall ≤0.90× and CPU ≤0.80× (the exact pair measured 0.89 × 0.80, 0.73 × 0.66 and 0.83 × 0.74 against the pinned unclamped launchers).
- Bank selection, invalid selectors and rejection codes unchanged.

## Risks

The floor holds performance cores high for the job; measured CPU falls on every path.
