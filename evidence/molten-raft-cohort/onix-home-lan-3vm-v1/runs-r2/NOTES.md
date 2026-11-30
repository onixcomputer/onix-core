# Operator notes: Molten cohort campaign runs at Aspen R2 (`onix-home-lan-3vm-v1`)

These runs are a record, not evidence: the operator decided on 2026-11-30 to run the production
evidence at Aspen R3, which fixes the campaign driver and the node daemon problems these runs
exposed. No R2 run enters an evidence bundle. Every run is kept whatever its outcome.

## Deployment during these runs

- Aspen R2 `1b4234753`, runtime binding `blake3:7b6c85bb…cdfe`, guests at `172.16.{0,1,2}.21`.
- Until onix-core 18ea2404 (2026-11-30 ~21:25Z) the node daemon ran Aspen's unpaced loop; after it,
  onix-core paced the loop (60 ticks per run, 60 s pause) and ordered `molten.service` after
  `nix-daemon`.
- Controller: brittonr on britton-desktop with RAM copies of the client key and the coordination
  operator key (`/run/user/1555/molten-controller`).

## Runs

| run | when (UTC) | outcome | note |
|---|---|---|---|
| `r2-20261130-no-fault.pre-pacing` | 21:06 | bounded-live-valid, checker valid | first register run on a fresh cohort, before the pacing change |
| `r2-20261130-no-fault.invalid` | 21:34 | incomplete, checker invalid | precondition failure: the register held 3 from the previous run while the workload declares `initial_value = null`; not a safety violation |
| `r2p-20261130-stale-epoch-replay` | 21:41 | incomplete | `failover-not-in-later-term`: the replay's member (bd1) was not the leader |
| `r2p-20261130-membership-probes` | 21:41 | bounded-live-valid | |
| `r2p-20261130-operator-recovery` | 21:41 | incomplete | `cold-restart-cohort-not-serving`: the runbook check reads once right after the members agree on a term |
| `r2p-20261130-no-fault` | 21:45 | bounded-live-valid, checker valid | after a full three-member wipe, bd1 started first |
| `r2p-20261130-stale-epoch-replay-2` | 21:45 | bounded-live-valid | bd1 led at capture |
| `r2p-20261130-operator-recovery-2` | 21:46 | bounded-live-valid | each step ended with a recorded wait until the member's signed status was ready |
| `r2p-20261130-temporary-partition` | 21:47 | bounded-live-valid, checker valid | |
| `r2p-20261130-process-restart` | 21:49 | incomplete, checker valid | fault operations in the 2-4 s leaderless window exceeded `max_uncertain`; ready declared on term agreement without a leader |
| `r2p-20261130-majority-stop` | 21:50 | incomplete, checker valid | same causes |
| `r2p-20261130-vm-reboot` | 21:51 | incomplete, checker valid | `evidence-denied:Recovery`: the rebooted guest's authority unit issued a fresh grant |
| `r2p-20261130-vm-power-loss` | 21:52 | incomplete, checker valid | the node daemon refused to restart without a clean shutdown receipt; recovered by the recorded operator step in `operator-steps/r2p-after-vm-power-loss.jsonl` |

`resets/*.jsonl` record every operator wipe (all three members together, never a subset) with
its pre-state, commands and post-state. `facts/` holds operator-observed facts (identity,
storage, sockets, NTP and the declared ping RTT method; the `.pre-pacing` set's RTT section
failed before ICMP was admitted between the cohort subnets).

## What R3 changes

Aspen changes `pace-node-control-service` (paced node loop, nix-daemon ordering, receipted
classification of an unclean prior run) and `harden-live-cohort-campaign-recovery` (pre-effect
denials and bounded retries, ready only on an agreed known leader, boot-cycle readiness
re-admission), plus the declaration amendment in `admit-live-raft-production-cohort`.
