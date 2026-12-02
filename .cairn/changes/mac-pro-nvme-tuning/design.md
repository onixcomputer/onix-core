## Selection

Compare 128, 512 and 1024 KiB in three rotated blocks. For each arm, evict only a disposable copy of the 2.26 GB pinned model file, then time its SHA-256 read both idle and during a nine-second direct `fio` reader at 1 MiB blocks and depth eight. Reject any model read that did not fetch at least 90% of its bytes from storage or match the expected digest. Record competing read bandwidth and buffered random 16 KiB p95 latency separately. Restore 128 KiB when the probe exits. Do not drop system caches or write raw devices.

Admit an arm only for at least 10% lower loaded cold median, at most 5% slower idle cold median, and at most 10% regression in bulk bandwidth or buffered random p95. Choose the best passing loaded median.

## Switch and rollback

A Mac-only systemd oneshot resolves the configured root PARTUUID, checks it against the mounted root, and checks the parent disk's Apple NVMe driver before writing the device's read-ahead setting. It verifies readback and stays active so stopping the unit or switching to the previous generation restores the 128 KiB baseline if the knob still holds this unit's value. No scheduler, device binding, non-root namespace, loader or network override is added.

Prebuild the exact native candidate with the existing kernel and initrd. Deploy from clean main using `onix-deploy britton-mac-pro --backend clan`, then check the service, readback, one matched cold-load probe, and the pinned USB/Tailscale management and recovery paths. The existing external boot hook may register the new system in the alternate slot; keep the old payload and recovery files.
