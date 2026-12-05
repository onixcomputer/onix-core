## Why

Large NUL-delimited file inventories can drive stock GNU sort to hundreds of MiB of process memory and use more CPU than necessary on the Mac Pro. A bounded external sort trades spill space for lower memory while preserving the byte ordering of `LC_ALL=C sort -z`.

## Scope

Add one opt-in Mac-only command. Do not change GNU sort, system locale, scheduler, filesystem mounts or storage policy.
