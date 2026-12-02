# Operator notes: Molten cohort campaign runs at Aspen R6 (`onix-home-lan-3vm-v1`)

Every run is kept whatever its outcome. A run whose summary is `bounded-live-valid` can enter an
evidence bundle; a failed first attempt stays on record beside its rerun. The R2 to R5 runs are a
record, not evidence (`runs-r2/NOTES.md` to `runs-r5/NOTES.md`).

## Deployment during these runs

- Aspen R6 `249e20febb7ef4939056360160034898c62fc8e8` (R5 plus `fail-fast-leader-without-quorum`
  and `admit-snapshot-catch-up-heal-deadline`): runtime binding
  `/nix/store/h8388c8hi394zhbqial1dyyylnyp82ww-molten-node-source-binding-v2` (`binding.json`
- Attestation `/nix/store/iyrkvp7wpxhd4nb8kkyl2ynggbrmxhi0-molten-node-source-binding-v2-attestation`,
  built on leviathan (17:46–18:30Z) and signed there with `molten-source-signer-1` together with
  the binding (signature `nMq2Xyf0…`). It was verified there with `molten source-binding
  verify-attestation --rebuild` (bit-identical, 18:31–18:48Z): `verification-20261201T183140Z.preserves`,
  `provenance_ref` `blake3:ba44022d…37`, `verification_ref` `blake3:2556a1d1…a0`. The binding was
  copied to britton-desktop with that signature.
- Cohort documents: `register` `/nix/store/0gr06id33pbcvxn8bysl5vn6n72yl3az-molten-raft-cohort.json`
  (`blake3:c8063616…2d`); `snapshot_catch_up`
  `/nix/store/56jq293a20nrp2zvl24c5mhyr39v1f66-molten-raft-cohort.json` (`blake3:599ee2f0…c3`).
- Hosts deployed from onix-core `3eac9215` 18:49–18:58Z (britton-desktop with `--build-host
  brittonr@britton-desktop`; a first attempt without it failed evaluating the private `molten`
  input as root). Each host pins its guest's R6 toplevel (`zk93dx3f…` bd1, `0yczks5z…` a1-1,
  `28k9y5y8…` a3-1). Guests deployed 18:59–19:02Z; each carries the binding's signature, and every
  guest's units came up active (`unclean_classification=none`).
- onix-core `78dc8d77` (repin to R6) and `3eac9215` (R6 campaign selections, run prefix
  `r6-20261201`; every selection passes `--dry-run`, and the catch-up selection carries the mark
  on its restart fault with a one-hour heal deadline).
- Guests at `172.16.{0,1,2}.21`; controller brittonr on britton-desktop with RAM copies of the
  client key and the coordination operator key (`/run/user/1555/molten-controller`).

## Runs

| run | when (UTC) | outcome | note |
|---|---|---|---|
| `r6-20261201-no-fault` | 19:03 | bounded-live-valid, checker valid | |
| `r6-20261201-temporary-partition` | 19:04 | bounded-live-valid, checker valid | |
| `r6-20261201-process-restart` | 19:05 | bounded-live-valid, checker valid | |
| `r6-20261201-majority-stop` | 19:06 | bounded-live-valid, checker valid | bd1 and a1-1 stopped, a3-1 survived. Every operation in the fault phase was answered within 270 ms (R5: writes waited out the 10 s deadline), and all members were ready 12 s after the heal. The campaign record does not show which member led, so the leader-survivor run below repeats it with a3-1 leading |
| `r6-20261201-vm-reboot` | 19:07 | bounded-live-valid, checker valid | |
| `r6-20261201-vm-power-loss` | 19:08 | bounded-live-valid, checker valid | |
| `r6-20261201-stale-epoch-replay` | 19:09 | bounded-live-valid | from a `LEADER_FIRST=1` reset |
| `r6-20261201-membership-probes` | 19:09 | bounded-live-valid | |
| `r6-20261201-majority-stop-leader-survivor` | 19:14 | bounded-live-valid, checker valid | From a `LEADER_FIRST=3` reset (onix-core `d246d951`). An unchallenged probe of every member just before the run reported term 4 with a3-1 leading, so the survivor led when bd1 and a1-1 stopped. The fault phase took 10 s (hold 5 s); its 51 operations were all answered within 1.9 s (p50 10 ms). The two slowest were reads already waiting at a3-1 when it lost contact, answered `fail` once its acknowledgement window ran out. No write waited out the 10 s deadline, and all members were ready 11 s after the heal (R5: 100 s fault phase, 25 uncertain outcomes, no member ready within 30 s). After the run every member reported term 6 with a3-1 leading (see Aspen findings) |
| `r6-20261201-snapshot-catch-up` | 19:21–19:36 | bounded-live-valid, checker valid | The import accepted it (R3: `Bounds`, R5: `Fault`). Catch-up workload deployed 19:16–19:20Z (onix-core `c1d865b1`), reset on its cohort document `56jq293a…`; bd1 led at the start. bd1 stayed down for the whole 668 s fault phase, within the restart's one-hour heal deadline, and all members were ready 47 s after the heal. In the fault phase 1,713 writes succeeded at p50 797 ms and p90 1,324 ms, and 129 reads at p50 382 ms; the 906 writes sent to the stopped bd1 failed at once. In the control phase writes took p50 603 ms |
| `r6-20261201-operator-recovery` | 19:49–19:51 | bounded-live-valid | The rollback landed on the register generation. The guests returned to `register` (onix-core `d34d7922`, 19:36–19:42Z), then took the `deployLabel` bump (`9aab1189`, 19:42–19:49Z), whose generation has the same four Molten unit files. Before the run each guest's previous generation was the register one with the same coordination authority unit. After the run every guest was back on its labelled generation with all units active, and every member reported term 4 with bd1 leading |
| `r6-20261201-resource-soak` | 00:05–11:35 | bounded-live-incomplete, `soak:gap` | 11.50 h, 41,311 samples per member. Controller stalls broke the 5 s sample-gap bound 3–5 times per member, the longest 17.7–18.2 s at about 10:09Z (the first at 00:07:39Z). Everything else held: one coordination PID per member with 0 restarts, memory at most 11.0 MiB (peak 15.0 MiB) of 4 GiB, at most 6 tasks and 15 fds, redb 536 KiB throughout. In this record its `effects.jsonl` (66 MiB) and `soak.json` (49 MiB) are stored zstd-compressed (`.zst`, `--long=27`); `uncompressed.b3` lists the BLAKE3 of the originals, and `summary.json`'s `effects_ref` names `effects.jsonl`'s |
| `r6-20261201-resource-soak-2` | 12:05–23:35 | bounded-live-valid | 11.50 h, 41,227 samples per member under the 30 s gap bound. The largest sample gap was 6.1 s at a1-1 and a3-1 and 5.4 s at bd1, which would have broken the old 5 s bound. One coordination PID per member with 0 restarts, memory at most 10.5 MiB (peak 14.6 MiB) of 4 GiB, at most 4 tasks and 15 fds, redb 536 KiB throughout. `effects.jsonl` and `soak.json` are stored zstd-compressed, as for the first soak. Conditions changed during the run (see below) |

The resource soak (`r6-20261201-resource-soak`, 11 h 30 min) started from the user timer
`molten-r6-resource-soak` on britton-desktop at 2026-12-02 00:05Z, after the 00:00 grant renewal
restarted coordination, so that one coordination PID spans it before the 12:00 renewal. It runs
`campaigns.sh resource-soak` (a reset, `r6-11-before-resource-soak`, then the campaign) and samples
from 00:05:27Z.

At 00:07:39Z the controller made no ssh connection to any guest for 5.5–6.1 s (bd1 39.3 s →
44.8 s, a3-1 38.6 s → 44.6 s in the guests' sshd logs), longer than the soak's 5 s sample-gap
bound, so this run will most likely report `gap` when it ends at about 11:35Z. britton-desktop
was at load average 28–43 from other agents' builds, and its journal shows nothing at that
moment. Every other reading at 02:59Z was clean: each member's coordination PID unchanged with 0
restarts, memory 8–9 MiB of 4 GiB, 3 tasks, 12 fds, redb 536 KiB, sample gaps about 2 s.

The operator chose a rerun with a 30 s gap bound (onix-core `44e5c273`,
`r6-20261201-resource-soak-2`; the reason is in `deployment.ncl`). The user timer
`molten-r6-resource-soak-2` fires at 2026-12-02 12:05Z, after the 12:00 renewal, with CPU and IO
weight 10000 against the default 100 of the agents' build units in the same slice. Its
`soak-rerun.sh` starts the rerun only if the first soak has finished and is not
`bounded-live-valid`, from a pinned copy of the selection (`selections/resource-soak-2.json`,
`blake3:9a1d763d…f8`), and logs to `soak-rerun.log`.

The rerun ended `bounded-live-valid` at 23:35Z. At about 16:45Z, partway through it, the guests' VM
units on all three hosts were changed at runtime to `MemorySwapMax=0`, `MemoryMin` 4352M and
`CPUWeight=10000`, with no restart. RTT measurements under this soak had shown every pair with
molten-vm-bd1 far outside the declared bound (p99 up to 240 ms, max 946 ms), because 3.9 GB of
bd1's 4 GiB guest memory was swapped out on a memory-starved britton-desktop (43 GiB of swap in
use). a1-1 and a3-1 had 2.2 GB and 0.9 GB swapped from earlier pressure. onix-core `674d3018`
makes the setting permanent from each VM's next start. These runs are a record for Aspen R6, not
admission evidence: R7 changes the runtime, and a policy names one startup source binding.

## Aspen findings

- (Observation, R6.) In `r6-20261201-majority-stop-leader-survivor` the surviving leader a3-1 refused
  work at once and recovered within the campaign bounds, but the term moved from 4 to 6 between the
  probe before the run and the probe after it, with a3-1 leading at both. So a returning member
  most likely started an election before it heard a3-1, and a3-1 won again, rather than the
  returning members simply rejoining its term as `fail-fast-leader-without-quorum`'s design
  expects. Aspen has no pre-vote. The run does not show which member started the elections.
