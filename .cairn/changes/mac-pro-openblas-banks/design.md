## Operator use

For two independent medium-sized OpenBLAS jobs, run one in each shell:

```sh
# Shell 1
mac-pro-openblas-run --bank 0 ./matrix-job input-a.bin
# Shell 2
mac-pro-openblas-run --bank 1 ./matrix-job input-b.bin
```

Bank 0 selects CPUs 4–11; bank 1 selects CPUs 16–23. Each starts with an eight-thread OpenMP team and sets process affinity via `taskset`. Use this only when the current cgroup allows the selected cores and the application does not override its own team size or affinity. It is not an exclusive reservation. The ordinary launcher remains at sixteen threads with the caller's affinity, and unwrapped commands remain unchanged. Recheck CPU numbering after a topology change.

## Qualification

Run paired FP32 and FP64 GEMM at dimensions 512 and 1024 with the pinned OpenBLAS. Compare bank mode with both the sixteen-thread launcher and unpinned eight-thread jobs. Require at least 15% lower median batch time than sixteen threads for every shape, no greater CPU time than sixteen threads, at most 8% slower than unpinned eight threads for any shape, and at least 8% lower sum of the four median paired CPU times than unpinned eight threads. Report the actual starting masks and team sizes, verify exact matrix digests and reference cells, and exercise invalid selectors and the ordinary launcher. Repeat with the exact staged and installed command.
