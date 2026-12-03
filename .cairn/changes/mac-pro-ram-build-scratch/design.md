## Operator use

From a trusted Nix operator session on the Mac Pro, select the workspace explicitly:

```bash
mountpoint -q /run/mac-pro-ram-builds &&
  nix build --store daemon --option build-dir /run/mac-pro-ram-builds .#attribute
```

The mount is limited to 24 GiB and 524288 inodes across all users of that workspace. It allocates space as needed; use the disk-backed default for builds that may exceed either limit. The top-level directory is root-owned (0711), so builders can traverse but cannot create entries there; Nix still manages each build directory. The mount is `nosuid,nodev`, allows normal build helper execution, and explicitly uses the existing base-page policy. Data left in build directories is volatile. Completed outputs and Nix metadata remain in the normal on-disk store.

## Qualification

Compare the actual daemon's default ext4 workspace and the qualified tmpfs options using six fresh derivations per batch. Each extracts and copies a fixed 12,288-file tree, runs an executable helper from its sandbox workspace, and emits a normalized tree digest. Verify filesystem type, the daemon cgroup and four-worker hint inside the builder. Require at least 15% lower median elapsed time over four counterbalanced samples per arm, with identical output digests. Repeat through the installed mount after the Clan switch, while confirming the default stays disk-backed and boot and management paths are unchanged.
