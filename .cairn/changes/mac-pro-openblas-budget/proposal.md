## Why

Two concurrent jobs using the pinned OpenMP build of OpenBLAS each request all 24 CPUs by default. Limiting the team size per job can reduce contention and CPU time on the M2 Ultra.

## What changes

Add a Mac-only opt-in launcher that gives the invoked process a measured OpenMP team size. Keep the OpenBLAS package, system environment and CPU policy unchanged.
