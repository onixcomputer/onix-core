# Operator notes: Molten cohort campaign runs at Aspen R3 (`onix-home-lan-3vm-v1`)

These runs are a record, not evidence. They exposed five Aspen defects (see "Aspen findings").
Two of them stop R3 from producing a complete set:

- molten-vm-bd1's node daemon has crash-looped since the vm-power-loss run, so the soak cannot hold
  one coordination process.
- The importer denies the snapshot catch-up profile.

The production evidence therefore runs at Aspen R4, which fixes all five, and every bundle binds
one binding. No R3 run enters an evidence bundle. Every run is kept whatever its outcome, and a
failed first attempt stays on record beside its rerun.

## Deployment during these runs

- Aspen R3 `9b6747e17b91aba8b34f56e9608726449cb37344`: runtime binding
  `/nix/store/8qkwsls0q17lbbchbq9hhvfrb7bla81j-molten-node-source-binding-v2`
  (`binding.json` `blake3:3666423c…f2`, executable `blake3:52eb6c21…95`).
- Attestation `/nix/store/3g1ix7vk8k47sjc88rwfnqqdkjlkzxd3-molten-node-source-binding-v2-attestation`,
  signed with `molten-source-signer-1` in leviathan's store and verified there with `--rebuild`
  (bit-identical): `verification-20261201T031658Z.preserves`, `verification_ref`
  `blake3:f7ddf501…11`.
- onix-core `50c793cb` (repin; the guest tag drops the R2 paced-loop override and sets
  `uncleanRestart = "classify"`), `8935af63` (R3 selections), `3b4bcf55` (vm-reboot rerun id),
  `666c64e0` (temporary `snapshot_catch_up` workload). Hosts deployed 03:35–04:30Z, guests
  04:30–04:33Z; the snapshot workload 05:00–05:07Z.
- Guests at `172.16.{0,1,2}.21`; controller brittonr on britton-desktop with RAM copies of the
  client key and the coordination operator key (`/run/user/1555/molten-controller`).
- Measured RTT (`facts/r3-20261201/rtt.jsonl`): p99 0.9–6.3 ms, max 7.4 ms per ordered pair.

## Runs

| run | when (UTC) | outcome | note |
|---|---|---|---|
| `r3-20261201-no-fault` | 04:37 | bounded-live-valid, checker valid | |
| `r3-20261201-temporary-partition` | 04:37 | bounded-live-valid, checker valid | |
| `r3-20261201-process-restart` | 04:39 | bounded-live-valid, checker valid | incomplete at R2 |
| `r3-20261201-majority-stop` | 04:40 | bounded-live-valid, checker valid | incomplete at R2 |
| `r3-20261201-vm-reboot` | 04:41 | incomplete, checker valid | bd1's node restart was denied: `service-lock-bound` (see below) |
| `r3-20261201-vm-reboot-2` | 04:53 | bounded-live-valid, checker valid | after the bd1 operator step |
| `r3-20261201-vm-power-loss` | 04:55 | bounded-live-valid, checker valid | the node restarted through the receipted unclean-run classification, no operator step; its node daemon began crash-looping at 04:59:01, after the run closed (see Aspen findings) |
| `r3-20261201-stale-epoch-replay` | 04:58 | bounded-live-valid | reset with bd1 up first |
| `r3-20261201-membership-probes` | 04:58 | bounded-live-valid | |
| `r3-20261201-operator-recovery` | 04:58 | incomplete | `runbook:rollback-action-failed`: every guest's previous generation ran R2 |
| `r3-20261201-snapshot-catch-up` | 05:07–06:21 | incomplete, checker valid | `import:… evidence-denied:Bounds`: the importer caps (4096 events, 8 MiB) sit below the admitted catch-up profile (8192, 16 MiB). All three members ended ready with stable membership. bd1's node daemon crash-looped throughout |

## Operator steps

- `operator-steps/r3-reincarnate-bd1-node-root.jsonl` (04:51Z): molten-vm-bd1's node root held a
  control-service lock from an R2 serve run (2026-11-30T21:07Z), left beside a later clean
  shutdown that R2's operator `node stop` wrote after the R2 power-loss run. R3's `node serve`
  denies every run while that lock binds another startup, and the module loop reran the denied
  run about three times a second (7 min 52 s CPU in 9 min 51 s, 32.9 MB written). After the
  first vm-reboot run, the receipted classification denied the restart for the same lock. The
  runbook (`docs/handbook/node-workflows/diagnosing-restart-and-lock-inconsistency.md`) forbids
  deleting the lock; the old root was moved aside whole
  (`/var/lib/molten.r2-stale-service-lock-20261201T045135Z` on the guest) and the module
  initialized a fresh root. Facts are recollected after it.

## Resets

`resets/*.jsonl` record every operator wipe (all three members together, never a subset). From
`r3-08` the reset counts a coordination unit that ended `failed` as stopped: on molten-vm-a1-1
(04:53:34Z) the host read a truncated `coordination-stop.json` (`EOF while parsing a value at line 1
column 0`) and exited, so `reliability service stop` timed out and the unit ended `failed`.

## Aspen findings (fixed in Aspen R4; not deployed for these runs)

- A serve run denied before its first tick was rerun immediately by the R3 module loop
  (`pace-denied-serve-runs`).
- `reliability service stop` writes its request non-atomically and the host's reader fails on a
  torn read (`publish-coordination-stop-atomically`).
- The vm-power-loss cut left 20 zero-length files on molten-vm-bd1, all written in the last 30 s
  before the cut (04:55:14–04:55:44): 7 ledger content members, their 7 import receipts and 6
  service heartbeats. A serve run re-imports the same heartbeat values each run, so from 04:59:01
  every `molten node serve` run exits 1 about 116 s after it starts (`malformed packed Preserves
  input: packed input ends inside a value`, the torn member of tick 23).
  `molten-coordination-authority` and `molten-coordination` are bound to `molten.service`, so
  bd1's coordination restarted with it every ~2 min until the catch-up run stopped it.
  stale-epoch-replay, membership-probes and operator-recovery ended before the first exit
  (`repair-torn-content-store-members`).
- The live evidence importer denies `Bounds` for any profile above 4096 events or 8 MiB, while
  profile admission accepts up to 131072 events and 128 MiB, so the snapshot catch-up profile can
  never import (`align-live-evidence-import-bounds`).
- In the catch-up run, with molten-vm-bd1 stopped for the fault phase, successful writes took p50
  4.5 s and p90 7.9 s, against about 0.6 s with all three members up. Throughput fell from 5.0 to
  about 0.7 operations a second for 70 minutes. Each send round waited for the stopped member's
  dial to time out (`bound-stopped-peer-send-rounds`).
