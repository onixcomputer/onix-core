## Why

`mac-pro-burst-run` pins a 768 uclamp floor, chosen as the smallest floor that met a short-callback latency gate. On a heavier short compute burst (three one-frame x265 renders), the same floor leaves 18% of the wall time on the table: the encoder's worker spin-waits resolve faster at a 1024 floor, so both wall and aggregate CPU fall.

## What Changes

- Raise the burst floor from 768 to 1024.
- The launcher keeps its shape: no affinity change, literal argument passing and exit-status propagation are untouched.

## Impact

- Affected spec: Mac Pro burst CPU boost.
- Short interactive compute bursts finish sooner and burn less CPU; long jobs should keep using the banked launchers, not the burst wrapper.
