## Why

Long background jobs started with stock commands can spread across every logical CPU and steal time from a foreground render. On the Mac Pro, confining them to the efficiency cluster keeps the performance bank available.

## Scope

Add one opt-in Mac-only background runner. Keep stock commands, CPU policy, slices and boot unchanged.
