## Why

The Mac Pro exposes separate P-core and E-core performance monitoring units, but the installed system has no `perf` command. Named hardware counters let operators compare equal work on the two core classes before changing affinity or build budgets.

## What changes

Expose the pinned Nixpkgs `perf` command on this Mac only. Leave the kernel, profiling permissions, scheduler, and system services under the existing policy.
