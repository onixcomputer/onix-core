## Why

The JSON reporter defaults to three lanes, chosen when the CPU bound was the deciding factor. Under the clamp the CPU cost of extra lanes is flat: eight lanes finish the 72-document heavy set in 49% of the three-lane wall with the same aggregate CPU and byte-identical output.

## What Changes

- Default `--lanes` to eight; the flag still accepts 1..8 for callers wanting the previous pacing.
- Ordered concatenation, pinning and validation are untouched.

## Impact

- Affected spec: three-lane JSON reporting.
- Default JSON reports nearly halve.
