# Isolated Spark experiment preparation

## Decision

Keep the package outside every active NixOS, Clan and model-launch import path. Human-authored profiles and workloads live in Nickel. Python standard-library programs export plans, issue explicitly authorized bounded benchmark requests, collect read-only observations and summarize results. They never apply a profile or change clocks. Existing launchers remain untouched because their container replacement and transport defaults are unsuitable for preparation.

## Experiment contract

The current runtime, not an old script's defaults, defines the baseline. Bind observations to the selected container/image/source facts without secrets. Compare one independent axis at a time: batching budgets 2048/4096/8192, supported speculative draft lengths around the current three tokens, context 128k/256k versus the existing 1M ceiling, sequence caps 4/8 versus 32, and clocks 2000 versus 2200 MHz. Speculative-token and sequence changes also require corresponding CUDA graph shapes. Model, TP3 topology, sampling/parsers, RDMA transport, GPU memory fraction and the validated kernel/driver stay fixed unless the selected experiment explicitly owns that axis.

Lower context/concurrency candidates are explicit capability reductions, not new fleet defaults. Smaller context alone is not a claim that a fixed GPU/KV budget is returned to the OS. GPU clocks are operator-controlled in a later approved trial. Driver power is not wall power.

## Workloads and measurement

Prepare short arithmetic, code-reasoning and function-call checks plus long-context retrieval at 2k/32k/128k target sizes and concurrency 1/2/4. Token counts must come from the server tokenizer/usage, not character estimates. Cold-prefix cases vary early prefixes; warm-prefix cases exclude warm-up and distinguish intended reuse from measured cache evidence. Never globally flush caches for a benchmark.

SSE events may contain multiple output tokens. Report time to first visible output, stream chunk gaps and count-derived token latency with precise names. Do not invent per-token timestamps from chunk arrival. Require trustworthy completion usage and a complete stream for throughput accounting. Aggregate throughput uses successful output tokens over the measurement interval, not a sum of overlapping per-request speeds. Correctness includes structured output and tool arguments, not merely an HTTP 200.

Read-only resource snapshots preserve explicit missing/error observations. Wall-energy integration uses externally supplied, timestamped total fleet power in watts, requires coverage of the exact measurement interval and performs no extrapolation. Without that input, joules/token is unavailable rather than estimated from GPU readings.

## Execution and recovery boundary

Plan/import paths perform no network I/O. Benchmark execution requires an explicit execution switch and a selected loopback API endpoint, normally an operator-owned SSH tunnel. Plans do not establish that the server actually runs the labelled profile. Record this distinction. No prepared command adopts a configuration, recreates a container or resets a clock.

Later launch-configuration comparisons require a maintenance window for the complete TP3 group, with exact original container/image/configuration retention, worker-before-head restoration and a real serving check. Do not invoke the older rollout launcher as a shortcut. Preserve the validated cohort, swap, production cache and boot defaults.

## Verification and non-claims

Exercise the actual offline CLI and a throwaway local HTTP tokenizer/SSE service, then run focused behavioral tests, the root Python suite, Nickel exports and native Cairn validation/gates. Local stream smoke proves harness behavior only. CPU-only pinned-runtime validation proves only the admitted configuration/source path. No production model requests, throughput comparison, energy saving or GPU launch is authorized by this change. Keep all such limits in the receipt and runbook.
