# Eight-thread paired Whisper

## Why

The paired Whisper preset still runs four threads per stream on an eight-core
bank. On the base.en JFK fixture, eight threads per bank transcribe each stream
in 0.694x the wall time at 1.08x CPU, and two concurrent streams on the two
banks show the identical 0.694x with byte-identical transcripts. Whisper's
encoder/decoder scaling is bank-bound, not thread-bound, at four.

## What Changes

- `mac-pro-whisper-pair.opts`: `--threads 8` (was 4); every other flag and
  the CLI are untouched.

## Impact

- Affected specs: `mac-pro-whisper-eight` (MODIFIED
  `onix.britton-mac-pro.whisper-cpu-banks`)
- Affected code: `machines/britton-mac-pro/whisper-pair.opts`
