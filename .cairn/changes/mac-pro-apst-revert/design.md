# Design

## Decision

Delete the three-line `boot.kernelParams` block. No other input changes.

## Measured after activation

| read, median | before 177 (APST on) | after reboot (APST off) |
|---|---|---|
| back-to-back 64 KiB | 167 us | 166-173 us |
| 150 ms idle, sleep | 892 us | 877-902 us |
| 150 ms idle, busy spin | not measured | 866-877 us |

The busy-spin arm rules out CPU idle; APST-off changes nothing.

## Risks

- The running kernel keeps the inert parameter until the next reboot; removing
  it from the generation restores the previous command line at that point.
