## Phase 1: Prepare without adoption

- [x] [serial] Locate existing tooling and define isolated file ownership and the no-cutover boundary. r[spark.optimization.isolation]
- [x] [parallel] Prepare representative short, coding, tool-call, long-context and warm/cold-prefix workloads with a bounded benchmark runner. r[spark.optimization.workload]
- [x] [parallel] Prepare independent scheduling-budget candidate plans. r[spark.optimization.candidates]
- [x] [parallel] Prepare speculative candidates and matching CUDA graph plans against the actual pinned runtime, recording source support separately from unavailable CPU instantiation and untested GPU launch. r[spark.optimization.runtime]
- [x] [parallel] Prepare explicit context and concurrency capability-tradeoff candidates without changing defaults. r[spark.optimization.candidates]
- [x] [parallel] Prepare the 2000/2200 MHz comparison and exact external wall-energy accounting without changing clocks. r[spark.optimization.power]

## Phase 2: Exercise preparation and record boundaries

- [x] [serial] Exercise the offline and local HTTP CLI paths, complete/error streaming semantics, correctness checks and token/timing/resource accounting. r[spark.optimization.measurement]
- [x] [serial] Document explicit execution, whole-group maintenance and exact recovery limits in the existing operator runbook. r[spark.optimization.recovery]
- [x] [serial] Run applicable Python, Nickel and native Cairn checks, retaining local-versus-production evidence boundaries. r[spark.optimization.isolation]
