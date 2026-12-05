## Context

Measured on the running Mac Pro (generation 126) at 2560×1440, three rotations per arm, bank 4–11:

| format | stock | four-frame pool | eight frame threads |
|---|---|---|---|
| 8-bit, 96 frames | 2.472 s / 25.6 s CPU | 1.633 / 12.5 | 1.271 / 15.9 |
| 10-bit, 96 frames | 2.631 / 27.8 | 1.920 / 14.9 | 1.474 / 18.8 |

Sizes differed by one byte at most (2558213–2558214 and 2638352–2638353) and source PSNR matched exactly (38.216 dB and 20.616 dB). Eight frame threads cost 27% more CPU and 30% more peak RSS but cut 22–23% of wall time; at 4K the launcher already accepts that trade.

## Decision

Use `height >= 1440` for the eight-frame-thread shape. The 1080p branch keeps the pool it was qualified with, and the 4K branch keeps eight threads.

## Gates

- 1440p: wall ≤0.85× the previous four-frame pool, worst ≤0.90×, size within 0.5%, PSNR within 0.3 dB.
- 1080p at both depths and 4K 8-bit: identical output sizes and source PSNR to the installed launcher, and wall within 1.10×. Matroska segment UIDs are random per mux, so byte hashes are not a gate.
- Unknown flags and operands keep exiting 64.

## Risks

Heights between 1080 and 1439 lines stay on the pool shape; they were already there, so only the 1440p-and-taller band changes.
