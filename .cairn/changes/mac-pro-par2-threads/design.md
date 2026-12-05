## Context

Measured on the running Mac Pro (generations 131–132) creating parity over 512 MiB in 16 files, bank 4–11, outputs hashed after every run:

| redundancy | auto | -t4 | -t8 | -t12 |
|---|---|---|---|---|
| 5% (default) | 1.068 s / 3.53 s CPU | 0.937 / 3.34 | — | — |
| 30% | 2.447 / 13.55 | 3.421 / 13.80 | 2.420 / 13.77 | 2.299 / 13.62 |

The 5% confirmation run, four rotations: auto 1067.5 ms, four threads 937.3, six 1010.8, with identical recovery-file digests. At 30% the four-thread shape is 40% slower than auto, which is why the rule stops above 10%.

## Decision

Inject `-t4` only for create-mode invocations whose redundancy is numeric and ≤10%, or absent (par2's 5% default), and only when no `-t`/`-T` is supplied. Everything else keeps auto.

## Gates

- 5% create: recovery files byte-identical to the installed launcher, wall ≤0.92×, CPU ≤1.0×.
- 30% create: byte-identical and within 1.10× of the installed wall (no injection).
- Verify/repair: identical reports and within 1.10× wall.
- An explicit `-t2` stays honored and byte-identical; invalid usage exit codes are unchanged.

## Risks

The rule reasons from arguments, not from the image; a create-mode call that hides redundancy behind defaults other than 5% still receives four threads. That is the same shape the default case needs.
