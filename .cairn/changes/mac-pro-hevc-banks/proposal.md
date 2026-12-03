## Why

Two unrestricted x265 processes each create a pool of 24 workers on the M2 Ultra. Limiting the pools alone did not meet the CPU-time gate, and `taskset` did not hold the requested masks after the encoder created its workers.

## What changes

Expose two opt-in systemd slices with disjoint eight-core Avalanche CPU masks and a matching x265 worker budget. Keep four frame threads and WPP, and leave all existing encoders, services, slices, devices and boot inputs unchanged. The workload is paired software HEVC encoding, not hardware HEVC encoding.
