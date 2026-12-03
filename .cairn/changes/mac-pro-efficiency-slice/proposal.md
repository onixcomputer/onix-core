## Why

On the M2 Ultra Mac Pro, CPU-bound background jobs compete with foreground encoding for the faster Avalanche cores. Give the operator an explicit way to run deferrable work on the eight Blizzard cores instead.

## What changes

Add a host-only, opt-in `macprobackground.slice`. Leave default scheduling, CPU frequency policies, the kernel, and management unchanged. Switch via the Clan backend of `onix-deploy` from `onix-core` main only after the candidate passes its build and boot-input checks.
