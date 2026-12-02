## Why

The M2 Ultra reviewer rounds repeated references down to the last 512-token boundary. This discards causal KV rows that already match the next request. Smaller GPU prefill blocks recover more of the prefix but slow fresh requests substantially.

## What changes

- Keep the 512-token GPU prefill schedule and carry forward only verified identical prefix rows, including a partial block, within the existing caller-local cache limit.
- Update only the qualified `onixpkgs` reviewer pin and activate the Mac Pro through Clan after native prebuild and physical parity checks.

## Impact

Only the Mac Pro uses this package in the fleet. The wheel, model, Vulkan ICD, SSH command allowlist, routing, boot payloads, and 1024 KiB NVMe read-ahead policy are unchanged. A prior system generation retains the old reviewer.
