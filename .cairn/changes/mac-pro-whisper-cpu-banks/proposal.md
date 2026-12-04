## Why

Two independent CPU-only speech transcriptions can occupy separate Avalanche core banks instead of waiting for one process to finish both clips or using a shared scheduler pool. The paired path improves elapsed time while preserving complete timestamped transcripts.

## What changes

Expose the locked AArch64 Whisper CLI and an opt-in four-thread preset for independent local inputs. Do not install model weights, start a service, replace commands, or change execution policy.
