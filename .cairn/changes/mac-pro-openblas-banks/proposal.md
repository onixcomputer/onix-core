## Why

Two concurrent medium-sized OpenBLAS jobs can still contend with the existing sixteen-thread preset. Separate groups of Apple performance cores avoid that overlap without changing the default launcher or the host scheduler.

## What changes

Add an opt-in `--bank` argument to the existing Mac Pro launcher. Bank mode starts an eight-thread OpenMP job on the chosen group of performance cores. The ordinary launcher, OpenMP wait policy and system-wide CPU policy are unchanged.
