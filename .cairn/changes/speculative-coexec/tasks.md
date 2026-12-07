# Tasks: Speculative co-execution engine & fuse3 fix

- [x] Add `pkgs.fuse3` to `machines/britton-desktop/configuration.nix` for `mantle.fusermount3` / `branchfs`
- [x] Author Lattice DAGs `workflows/speculative/fix-before-you-look.ncl` and `workflows/speculative/prewarm-closures.ncl` and verify with `lattice import --check`
- [x] Implement 7 atomic leaf scripts under `machines/britton-desktop/speculative-coexec/` passing `shellcheck -s bash`
- [x] Wire `machines/britton-desktop/speculative-coexec.nix` into `britton-desktop` bounded inside `agents.slice`
- [x] Verify `nix eval` on `britton-desktop` and pass Astra 6.2 audit
