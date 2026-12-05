## Why

Fixed-string searches across large local artifacts can use the Mac Pro's parallel readers and shared memory. Recursive search did not meet the CPU budget on small files. Optimize explicitly selected, stable large files instead.

## Scope

Add one opt-in launcher around the locked AArch64 ripgrep package. Keep GNU grep, recursive discovery, mounts, CPU defaults and management unchanged.
