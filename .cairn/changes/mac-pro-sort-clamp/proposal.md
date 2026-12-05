## Why

The manifest sort preset was the last pinned launcher without the floor. A 1 GiB NUL manifest sorts 6% sooner under the clamp with the same bytes; the gain is small because the fixture is partly ordered, but it is free and completes the sweep.

## What Changes

- Wrap `mac-pro-manifest-sort`'s sort exec in `uclampset -m 1024`.
- Parallelism, buffer size and arguments are untouched.

## Impact

- Affected spec: low-memory NUL manifest sorting.
- Manifest sorts run at the clamped shape.

## Gates

- Output digest identical.
- Wall ≤0.97× and CPU ≤0.97× the unclamped launcher.

## Risks

The floor holds performance cores high for the sort; measured CPU falls.
