# Kache fleet profile

This profile makes Home Manager the source of truth for `~/.cargo/config.toml`
on Aspen1, Aspen3, and `britton-desktop`. It configures Kache as Cargo's
`rustc-wrapper` and reads machine policy from `/etc/kache-rustfs/config.toml`.

Cargo uses a managed `cargo-rustc-kache-wrapper` automatically. The NixOS
`kache-rustfs.service` owns the daemon and its private RustFS credentials. No
manual `RUSTC_WRAPPER` export and no `kache init` run are needed.

## Managed defaults

- Cargo target dir stays on `/home/brittonr/.cargo-target`
- Cargo defaults to `build.jobs = 20` and `build.pipelining = true` on all three nodes
- Cargo dev and test profiles default to `debug = "line-tables-only"` to shrink
  compile/link time and target/cache disk usage (override with `CARGO_PROFILE_DEV_DEBUG=2`)
- Cargo uses the sparse crates.io registry protocol (`registries.crates-io.protocol = "sparse"`)
- Cargo keeps `net.retry = 3`
- Cargo keeps `term.quiet = false`
- All three nodes (Aspen1, Aspen3, and `britton-desktop`) use `/var/cache/kache-nix/user-brittonr`
- Aspen3 uses Aspen1's always-online RustFS endpoint (`http://100.100.103.95:39000`) instead of its optional USB4-backed local RustFS
- each node caps its local disk cache at 32 GiB and runs a daily `kache-rustfs-gc` timer
- kache uses the dedicated `onix-kache` RustFS bucket through the local daemon
- kache's daemon runs as the declarative NixOS service `kache-rustfs.service`
- Home Manager does not start a second user daemon
- kache's daemon idle timeout is disabled so systemd remains the lifecycle owner
- The wrapper checks for `$KACHE_CACHE_DIR/daemon.sock` before invoking `kache`
  so builds pass straight through to `rustc` with zero extra forks when the managed daemon is stopped
- The wrapper bakes the pinned `cc` and `mold` Nix store paths into `KACHE_KEY_SALT`
  alongside the resolved `rustc` path, then appends any user-supplied `KACHE_KEY_SALT`
- Cargo defaults `target.x86_64-unknown-linux-gnu.linker = "cc"`
- Cargo adds `-fuse-ld=mold` via target-specific rustflags so the compiler
  driver selects mold as the backend linker
- the compiler driver and `mold` are installed in the managed user environment
  and are also available to the wrapper process
- Cargo tools that set `RUSTC_WORKSPACE_WRAPPER` (for example cargo-octet's
  Dylint driver) bypass Kache automatically and execute the workspace wrapper
  directly; Kache only recognizes rustc-shaped arguments in wrapper mode
- Before exec'ing `kache`, the wrapper prepends a private read-only `cargo` shim
  to `PATH` (for Kache's subprocesses only, never installed in user `home.packages`)
  that forces `--frozen` (`--locked --offline`) and `KACHE_DISABLED=1`, preventing
  Kache 0.16.0's internal `cargo metadata` build-intent discovery from mutating or
  creating `vendor/**/Cargo.lock` files while preserving normal local and remote caching

## Aspen3 optional external storage

Aspen3's external NVMe and its RustFS, Kache, Celld and site services are
manual opt-in. Boot, insertion and opening the mount directory do not start
them. Cargo still works while the storage group is off; compilation is uncached.

After verifying the backup and completing any required filesystem recovery,
start the storage group explicitly:

```bash
sudo systemctl start aspen3-usb-nvme.target
```

This mounts the existing filesystem by UUID, verifies its identity and writable
state, and prepares the private service directories before starting consumers.
It does not format the drive or move data onto the internal disk.

```bash
sudo systemctl stop aspen3-usb-nvme.target
```

Stopping the target stops its consumers and then unmounts the NVMe. The group
also stops if the mount disappears. Do not start it on the currently unrecovered
SSD: making storage optional does not repair its journal or establish a backup.

## First activation and rollback

First managed activation copies an existing manual `~/.cargo/config.toml` to
`~/.cargo/config.toml.pre-kache` before Home Manager takes over. If that backup
already exists, activation fails closed.

Manual rollback path:

1. Remove or narrow the `hm-kache-fleet` assignment in `inventory/core/users.ncl`
2. Add the `sccache` profile where the previous wrapper is required
3. Re-activate Home Manager
4. If needed, copy `~/.cargo/config.toml.pre-kache` back to
   `~/.cargo/config.toml`

Do not run `kache init`; it edits user files that this profile manages.

## Validation flows

### Smoke check wrapper wiring

```bash
cargo build --help >/dev/null
kache doctor
```

`kache doctor` should report the managed wrapper, config, local cache path, and S3 remote. Use `kache-rustfs-sync --dry-run` to test remote authority.

### Repeated clean build stats

```bash
cd /home/brittonr/git/chaoscontrol
kache purge
cargo build
cargo clean
cargo build
kache stats
```

The second build should show local cache activity. Treat the numbers as a pilot
signal, not a guarantee that normal edit/build loops improve: kache disables
Rust incremental compilation while it wraps rustc.

### Temporary bypass

```bash
KACHE_DISABLED=1 cargo build
```

This leaves the managed wrapper in place but makes kache pass through to
`rustc`. Tools that install their own Cargo workspace wrapper should not need
this setting; the managed wrapper passes those chains through before invoking
kache.
