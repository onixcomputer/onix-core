## Why

The par2 preset pins a performance bank but leaves the scheduler's utilization floor at its default. With the same 1024 floor generations 141-144 used for the encoders, the default create path finishes 8% sooner and spends 17% less CPU; heavy redundancy is neutral. SquashFS restores were probed the same way and showed no response, so they stay unchanged.

## What Changes

- Wrap the par2 exec in `uclampset -m 1024` inside its bank pin, covering create, verify and repair.
- Thread injection, argument pass-through and validation are untouched.

## Impact

- Affected spec: accelerated PAR2 recovery.
- Default creates gain the floor; heavy, verify and repair calls are unaffected.
