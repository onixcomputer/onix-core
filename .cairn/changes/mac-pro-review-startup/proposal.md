## Why

Each offline review waits for serial SHA-256 verification and Python imports before using the M2 Ultra GPU. The immutable weights and the verified vendor import can use separate CPU cores without removing either integrity check.

## What changes

Verify the checkpoint on one temporary worker, using a read-only mapping for the weights, while the main thread verifies and imports the pinned vendor site. Join the worker before loading the checkpoint. Pin the resulting reviewer and switch only the Mac Pro through Clan after benchmark and parity gates pass.

## Impact

The checkpoint, vendor digests, GPU runtime, sandbox, SSH restrictions, prompt cache, kernel, and storage policy stay unchanged. This targets startup latency with warm file pages, not inference throughput.
