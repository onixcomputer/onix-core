## Policy

Keep `max-jobs = 6` and set `cores = 4`, giving supporting builders a `NIX_BUILD_CORES` hint of four. This allows up to 24 workers across six cooperative jobs; it is not an affinity or resource cap. Keep the daemon's `CPUWeight=50` and idle I/O priority. Builds with unusually high per-worker memory can still select fewer workers with `--cores`.

## Qualification

Through the live Nix daemon and its normal sandbox, realize six fresh native derivations per arm. Each compiles eight translation units and verifies object digests. Use no substitutes or remote builders; read back the builder cgroup and worker hint. Measure batches alone and with the same foreground H.264 encoder while all six have started. Require at least 8% lower median solo build time, no mixed build regression, and at most 10% higher median foreground latency. After the Clan switch, repeat with the installed default for the four-core arm and override only the three-core control. Preserve the CPU weight, boot, storage and management paths.
