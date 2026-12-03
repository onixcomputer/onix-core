## Operator use

Prefix each command in a pair of independent, medium-sized CPU matrix jobs:

```sh
mac-pro-openblas-run ./matrix-job input.bin
```

The launcher sets `OMP_NUM_THREADS=16` only for the invoked command and its children. That is a default OpenMP team size, not a CPU affinity rule or a hard thread cap. It applies to other OpenMP code in the same process, and applications can override it. The Mac's pinned OpenMP build of OpenBLAS ignores `OPENBLAS_NUM_THREADS` and `OPENBLAS_DEFAULT_NUM_THREADS` in this configuration. Run a command directly to keep its normal environment, particularly for larger jobs outside this qualification.

For two concurrent jobs, the optional [performance-core bank mode](../mac-pro-openblas-banks/design.md#operator-use) uses eight threads per job on separate CPU masks. The invocation above still uses sixteen threads and does not change affinity.

## Qualification

Use pinned OpenBLAS 0.3.33 for repeated FP32 and FP64 GEMM at dimensions 512 and 1024 on all 24 CPUs. Compare automatic selection with 4, 8, 12 and 16 threads per process. Select the smallest tested budget that reduces median paired batch time by at least 15%, does not increase combined measured CPU time, and keeps solo median time within 10% of stock for each shape. Compare every matrix digest with stock and check sampled cells against independent integer dot products. Qualify the exact staged and installed launcher, ordinary unwrapped commands, and unchanged boot and management inputs.
