## Why

`mac-pro-par2` passes arguments straight through, and par2cmdline-turbo auto-detects 24 threads on this host even when it runs inside the eight-CPU bank. At the default 5% redundancy the parity work per block is small, so 24 threads contend: four threads finish 12% sooner with less CPU and identical recovery files. At heavy redundancy the same cap loses 40%, so the rule must be scoped to low redundancy.

## What Changes

- When the operands create parity with numeric redundancy at or below 10% (or no redundancy option, the default), pass `-t4`.
- Leave heavy (`-r` above 10 or a target-size `-r`), explicit recovery-count (`-c`), verify and repair invocations on par2's automatic thread count.
- Never inject threads when the operator passes `-t` or `-T`.

## Impact

- Affected spec: accelerated PAR2 recovery.
- Default creates get the measured gain; heavy, repair and override paths keep their previous behavior.
