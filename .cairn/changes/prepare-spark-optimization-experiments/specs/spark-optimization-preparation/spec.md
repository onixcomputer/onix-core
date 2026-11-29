# Spark Optimization Preparation Specification Delta

## ADDED Requirements

### Requirement: Preparation remains isolated r[spark.optimization.isolation]

The preparation package MUST remain outside active machine, inventory, flake and model-launch configuration. Importing or planning MUST perform no network I/O. Preparation MUST NOT deploy, restart a process, issue production model requests, modify clocks, flush caches, write boot or firmware state, or change a live serving default.

#### Scenario: Operator reviews an experiment

- GIVEN the prepared package and existing production service
- WHEN the operator runs the default or plan command
- THEN candidate plans are emitted without contacting or changing the service
- AND prepared state is not presented as an adopted deployment.

### Requirement: Representative correctness workloads r[spark.optimization.workload]

The package MUST prepare short arithmetic, code-reasoning, tool-call and long-context retrieval cases with cold/warm-prefix variants and bounded concurrency. Measured token lengths MUST come from actual tokenizer or response usage, not character or word counts. Warm-up MUST be excluded from timed trials, and cache intent MUST be distinguished from observed reuse.

#### Scenario: Long-prefix workload is prepared

- GIVEN a selected target token length and cache case
- WHEN the operator explicitly runs that workload against a separately selected test endpoint
- THEN recorded input length is measured rather than guessed
- AND correctness is checked against a deterministic expected result without executing arbitrary model code.

### Requirement: Honest bounded streaming measurements r[spark.optimization.measurement]

Benchmark execution MUST require explicit execution authority and a loopback endpoint, enforce request/response/time bounds, preserve completion errors, and distinguish chunk arrival from actual token timing. Aggregate throughput MUST use measured successful output tokens over the measurement interval. Missing usage, incomplete streams, failed correctness and missing resources MUST NOT become successful zero-valued measurements.

#### Scenario: Server sends multiple tokens in one event

- GIVEN a streamed response containing multi-token chunks
- WHEN the runner computes latency and throughput
- THEN it reports client-visible output and chunk timing honestly
- AND does not fabricate individual token timestamps or sum overlapping per-request rates.

### Requirement: Independent opt-in candidates r[spark.optimization.candidates]

Prepared scheduling, context and concurrency profiles MUST change one independent axis from the observed baseline, with necessary dependent CUDA graph changes explicit. Capability-reducing context/concurrency profiles MUST remain opt-in and MUST NOT replace the existing fleet defaults.

#### Scenario: Operator selects a reduced context candidate

- GIVEN the existing long-context baseline
- WHEN a lower-context candidate is planned
- THEN the capability reduction and changed fields are explicit
- AND no active configuration is imported or changed.

### Requirement: Pinned-runtime speculative validation r[spark.optimization.runtime]

Speculative draft candidates MUST be prepared against the actual pinned runtime and include matching graph shapes. Evidence MUST distinguish source/configuration validation from GPU startup, model correctness and measured performance. A generic upstream feature description MUST NOT stand in for pinned-runtime support.

#### Scenario: Draft length changes

- GIVEN the selected container image and DSpark implementation
- WHEN a draft candidate is prepared
- THEN source/configuration evidence and required graph shapes accompany the candidate
- AND the package makes no unexercised GPU-launch or speedup claim.

### Requirement: Separate exact wall-energy accounting r[spark.optimization.power]

The 2000/2200 MHz comparison MUST remain an operator-controlled future experiment. Wall-energy accounting MUST use timestamped total-fleet wall-power samples covering the full measurement interval, integrate only within those bounds, and reject invalid or incomplete data. GPU driver power MUST NOT substitute for wall power.

#### Scenario: No wall meter data is supplied

- GIVEN a completed benchmark receipt without a wall-power trace
- WHEN a report is generated
- THEN wall energy and joules per output token are explicitly unavailable
- AND no estimate is substituted from NVIDIA readings.

### Requirement: Explicit maintenance and recovery boundary r[spark.optimization.recovery]

The operator runbook MUST identify the no-adoption state, exact execution controls, whole-TP3 maintenance requirement for launch changes, original-runtime retention and worker-before-head recovery. Local harness checks MUST be recorded separately from production performance observations.

#### Scenario: Prepared package is delivered

- GIVEN locally exercised tools and candidate plans
- WHEN preparation is reported complete
- THEN the operator can reproduce planning and local validation
- AND understands that production activation, a model restart and a measured speedup remain unauthorized and unobserved.
