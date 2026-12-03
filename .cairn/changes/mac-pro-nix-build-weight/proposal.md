## Why

Heavy native compilation can keep all 24 Mac Pro CPUs busy, delaying foreground work. The existing Nix core and job settings are hints to builds, not a contention policy.

## What changes

Use a lower scheduling weight for the Mac Pro Nix daemon and its local builders. The weight changes relative CPU time under contention; it does not cap throughput or reserve cores when there is spare capacity.
