## Context

Measured on generation 133 with 8-bit 4:2:0 fixtures, three rotations per arm, bank 4–11, preset 6 CRF 30:

| layout | auto (current) | lp=4 pin | lp=8 pin |
|---|---|---|---|
| 1080p60 96 frames | 1.469 s / 7.78 s CPU / 1958 MiB | 1.410 / 7.76 / 1287 | 1.491 / 7.81 / 2150 |
| 4K30 24 frames | 2.031 / 8.51 / 5564 | 1.693 / 8.22 / 3186 | 1.991 / 8.51 / 5698 |

Sizes and source PSNR matched exactly across arms (2807596 bytes / 41.826 dB and 2731812 / 42.004 dB). The 10-bit path already uses lp=4.

## Decision

Set `lp=4:pin=1` on every depth. It wins both layouts, and the RSS drop at 4K (0.57×) shows most of the auto memory was parked per-CPU buffers rather than working set.

## Gates

- 8-bit output size and source PSNR identical to the installed launcher; 4K wall ≤0.90×, 1080p wall ≤1.00×, CPU ≤1.00×, 4K RSS ≤0.70×.
- 10-bit regression within 1.10× wall with identical size and PSNR.
- Invalid flags and operands keep exiting 64; unreadable input and existing output keep exiting 66.

## Risks

SVT parallelism is lowered for 8-bit encodes; the measured wall time does not regress at either layout.
