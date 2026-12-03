## Policy

Set `CPUWeight=50` on this Mac's `nix-daemon.service`. Do not set a quota or affinity mask, change the Nix build budget, or change the existing `SCHED_BATCH` and idle I/O policy. Local builders are currently in the daemon's cgroup (`use-cgroups = false`). CPU shares depend on runnable peers at the same level of the systemd hierarchy; this is not reserved CPU capacity for every client.

## Qualification

Compare transient sibling services at build weights 100, 50 and 25 with a saturating native compile workload. Use a stock H.264 foreground encode; verify object and encode digests, compile/encode overlap, and an unlimited CPU quota. Require at least 15% faster median foreground latency, no more than 5% slower isolated compilation, and no more than 25% slower overlapping compilation. Choose the highest passing weight. These timings describe the matched cgroup workload, not all Nix builds.

Switch only with an idle Nix daemon. Verify the installed systemd and kernel weight, then realize a disposable native derivation through the real daemon without a substitute and check the builder cgroup and matching object digest. Repeat the matched contention probe, and keep the prior boot payload, resource policies and management paths unchanged.
