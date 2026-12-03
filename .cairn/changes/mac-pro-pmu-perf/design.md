## Operator use

Read `/sys/bus/event_source/devices/apple_{blizzard,avalanche}_pmu/cpus` for the current CPU lists. Pick a core listed by the same PMU as the events. On the qualified boot, CPU 0 is an E-core (`apple_blizzard_pmu`) and CPU 4 is a P-core (`apple_avalanche_pmu`). Use user-space events on a process you launch; there is no permission change to allow kernel counters or system-wide profiling.

```sh
cpu=0
pmu=apple_blizzard_pmu
taskset -c "$cpu" perf stat -e "$pmu/cycles/u,$pmu/instructions/u" -- sha256sum /path/to/input
```

For a comparison, repeat with `cpu=4` and `pmu=apple_avalanche_pmu` on the same warmed input. Confirm both counters are numeric and not multiplexed before using them. Do not infer whole-system throughput, energy, or a new default CPU mask from a single-thread benchmark.

## Qualification

Read hardware cycles and instructions under the existing unprivileged policy on two cores from each class. Compare hashes and instruction counts for the same fixed-size, in-memory SHA-256 workload. Check that a non-root kernel event is still denied. Prebuild against the same kernel, initrd, firmware, and management inputs, then repeat the check using the installed binary after the Clan switch without rebooting.
