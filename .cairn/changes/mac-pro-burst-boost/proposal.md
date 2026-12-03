## Why

Short CPU-bound work on the Mac Pro can finish before `schedutil` ramps the clock after idle. For latency-sensitive jobs, boost runnable tasks rather than switching whole clusters to the `performance` governor.

## What changes

Add an opt-in launcher for a per-task scheduler utilization floor. Leave governors, clock limits, CPU placement, and existing callers unchanged.
