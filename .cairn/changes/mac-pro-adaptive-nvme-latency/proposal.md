## Why

A full-rate bulk read on the internal Apple NVMe suppresses foreground random-read throughput. The existing opt-in hard cap helps but limits a bulk reader even when no foreground job needs the disk.

## What changes

Add a separate opt-in pair of Mac Pro slices for kernel I/O latency protection on the verified root NVMe namespace. When both workloads opt in, the kernel can throttle the bulk peer only as needed. Leave the fixed-cap slice, existing jobs, drive scheduler, read-ahead, and device permissions unchanged.
