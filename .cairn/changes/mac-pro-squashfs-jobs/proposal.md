## Why

`mac-pro-squashfs-restore` decodes with four processors inside an eight-CPU bank. An xz image decodes almost perfectly in parallel at a fixed 64 MiB cache: eight processors restore in half the time with the same aggregate CPU and the same peak RSS as four.

## What Changes

- Raise the default to eight processors and accept `--jobs 1..8` for callers that want the old pacing.
- Keep the bank pin, `-mem 64M`, strict errors, `-no-progress`, destination refusal and all validation.

## Impact

- Affected spec: bounded SquashFS restore.
- Default wall time halves on CPU-bound images; CPU time and RSS are unchanged in the measurement.
