## Why

Underclass rejects the cproof account when its included Codex allowance ends. Credit access remains available. This prevents pooled Sol requests that the upstream accepts.

## What Changes

- Correct credit-aware admission and reset decisions in the Underclass fork.
- Update only the `underclass` source pin.
- Deploy the generated Underclass unit through a persistent attachment and GC root.
- Verify live pooled Sol inference without reset redemption.

## Impact

The source revision changes quota admission, its regression tests, and existing documentation. Deployment preserves the current system generation, credentials, database, gateway configuration, and unrelated services.
