## Why

Native Nix builds that create and copy many short-lived files spend time on the ext4 build workspace. The Mac Pro has enough RAM to offer a bounded workspace for this workload without moving the store or changing normal builds.

## What changes

Mount a host-only tmpfs for explicit `build-dir` overrides. Leave the Nix store, default workspace, sandbox, scheduling and job budget unchanged.
