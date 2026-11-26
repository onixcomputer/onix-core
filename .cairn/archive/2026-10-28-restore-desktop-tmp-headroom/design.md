## Context

`/tmp` is the legacy-mounted ZFS dataset `datapool/tmp`, not tmpfs or the root filesystem. Its exhausted quota prevented Clan from creating `/tmp/tmpq5u68xxd`. The live quota was 258 GiB, while Disko declared 250 GiB. Existing activation code enforces the Git, Cargo target, and Kache quotas but not the temporary dataset quota.

The pool had approximately 581 GiB available. Multi-gigabyte directories under `/tmp` make broad deletion unsafe without inspecting their ownership and use. Existing configuration keeps boot cleanup enabled, and systemd supplies ten-day temporary-file retention. Retention policy is unchanged.

The directory usage scan reported 260 GiB under `/tmp`. Large reported directories included `/tmp/mantle-cargo-production-smoke-20261023` at 31 GiB, two Mantle Cargo directories at 15 GiB each, and numerous multi-gigabyte `mc-*` directories. All were retained; the repair performs no application-data cleanup.

## Decisions

### 1. Restore headroom without deleting files

Raise the live temporary quota to 320 GiB. This restores approximately 62 GiB of headroom while preserving all contents and a finite per-dataset limit. Leave unrelated datasets and their quotas unchanged.

### 2. Keep installation and activation consistent

Declare 320 GiB in Disko and enforce it in the existing `build-storage-zfs-properties` activation script. Check dataset existence before setting its quota, matching the neighboring activation blocks. Do not create datasets, alter mounts, or change cleanup policy in this repair.

### 3. Verify the actual failure path

Use Python's real `TemporaryDirectory` on `/tmp`, write and fsync a 1 MiB file, verify its contents, and remove the smoke directory automatically. Then run the user's Clan update without a `TMPDIR` workaround. Verify the runtime quota after the deployment attempt. No permanent test is needed for a quota-only machine configuration change.

## Verification

- Live quota change: `zfs set quota=320G datapool/tmp`; observed 61.9 GiB available immediately afterward.
- Temporary-directory smoke: passed creation, fsynced write, and byte-for-byte readback of 1 MiB on `/tmp`; smoke files automatically removed.
- Configuration evaluation: passed; the activation script evaluates successfully and derives the temporary quota directly from Disko's declaration.
- Cairn proposal, design, and tasks gates: passed. Canonical `nix run path:/home/brittonr/git/OnixResearch/cairn#cairn -- validate` passed with 76 specs validated and no issues.
- Clan retry: no temporary-storage error; reached the system build, then failed before activation on removed NixOS options `boot.initrd.systemd.enable` in `inventory/tags/common/initrd-ssh.nix:32` and `boot.initrd.verbose` in `inventory/tags/greeter.nix:25`. Those unrelated boot settings were left unchanged; the full system was not switched.
- Runtime activation smoke: executed the evaluated `build-storage-zfs-properties` script on the actual host successfully, independently of the blocked full deployment. The live temporary quota was 343597383680 bytes (320 GiB), with approximately 61.9 GiB available afterward; `/tmp` directory creation and file I/O were restored without deleting any existing data.

## Closeout

Archived on 2026-10-28 after merging the added temporary-storage requirement and both scenarios into `.cairn/specs/build-storage/spec.md`. The native archive command preserved the package; its epoch-dated directory was renamed to the actual archive date. No current documentation links named the old active-change path.

The original runtime evidence and deployment failure above remain historical observations, not a claim that the complete system deployed successfully. The repository quickstart now documents the manual spec merge and archive-date correction required for closeout.

