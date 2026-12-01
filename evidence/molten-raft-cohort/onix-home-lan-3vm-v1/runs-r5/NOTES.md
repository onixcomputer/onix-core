# Operator notes: Molten cohort campaign runs at Aspen R5 (`onix-home-lan-3vm-v1`)

Every run is kept whatever its outcome. A run whose summary is `bounded-live-valid` can enter an
evidence bundle; a failed first attempt stays on record beside its rerun. The R2, R3 and R4 runs
are a record, not evidence (`runs-r2/NOTES.md`, `runs-r3/NOTES.md`, `runs-r4/NOTES.md`).

## Deployment during these runs

- Aspen R5 `b79168877b515d3ebd559a5c7f76bb30aef6c83b` (R4 plus `publish-node-state-records-durably`):
  runtime binding `/nix/store/maig27zj3hdsnrbp9fhq7m2i9iq25cay-molten-node-source-binding-v2`
  (`binding.json` `blake3:19e48a0e…d5`, executable `blake3:ebb24026…06`).
- Attestation `/nix/store/76z9cjhbs4zh42zrb0j935y0mncd2k98-molten-node-source-binding-v2-attestation`,
  built on leviathan (40 min) and signed there with `molten-source-signer-1` together with the
  binding (signature `KnvlfVtt…`). It was verified there with `molten source-binding
  verify-attestation --rebuild` (bit-identical): `verification-20261201T140906Z.preserves`,
  `provenance_ref` `blake3:b5c27ea6…cb`, `verification_ref` `blake3:d8163016…6f`. The binding was
  copied to britton-desktop with that signature.
- Cohort document `/nix/store/b7xc3fzgb4msdhyfc6ldv4dxxis5xlvi-molten-raft-cohort.json`
  (`blake3:4272c42c…3b`), the `register` workload.
- onix-core `4a590998` (repin to R5) and `50d1a0a9` (R5 campaign selections, run prefix
  `r5-20261201`; every selection passes `--dry-run`). Hosts deployed 14:13–14:21Z (britton-desktop
  with `--build-host brittonr@britton-desktop`). Each host pins its guest's R5 toplevel
  (`6rkz79za…` bd1, `j3wksd4p…` a1-1, `78h2bxdg…` a3-1). Guests deployed 14:21–14:24Z from
  onix-core `acfe2e51`, which adds only the R4 run record. Each guest carries the binding's
  signature, and every guest's units came up active (`unclean_classification=none`).
- Guests at `172.16.{0,1,2}.21`; controller brittonr on britton-desktop with RAM copies of the
  client key and the coordination operator key (`/run/user/1555/molten-controller`).

## Runs

| run | when (UTC) | outcome | note |
|---|---|---|---|
| `r5-20261201-no-fault` | 14:24 | bounded-live-valid, checker valid | |
| `r5-20261201-temporary-partition` | 14:25 | bounded-live-valid, checker valid | |
| `r5-20261201-process-restart` | 14:25 | bounded-live-valid, checker valid | |
| `r5-20261201-majority-stop` | 14:26–14:28 | incomplete, checker valid | the leader survived the majority stop (see Aspen findings) |
| `r5-20261201-vm-reboot` | 14:29 | bounded-live-valid, checker valid | |
| `r5-20261201-vm-power-loss` | 14:29–14:31 | bounded-live-valid, checker valid | the fix for R4's finding held: bd1 restarted after the cut |
| `r5-20261201-stale-epoch-replay` | 14:31 | bounded-live-valid | bd1 led at capture after the `LEADER_FIRST` reset |
| `r5-20261201-membership-probes` | 14:31 | bounded-live-valid | |
| `r5-20261201-snapshot-catch-up` | 14:38–14:50 | incomplete, checker valid | `import:… evidence-denied:Fault` (see Aspen findings); all members ready with stable membership. Catch-up workload deployed 14:34–14:37Z (onix-core `dbe823be`) and reset on its cohort document |
| `r5-20261201-operator-recovery` | 14:56–14:57 | incomplete | `runbook:rollback-cohort-not-serving`. Every action exited 0, including the rollback and the wait until each member reported ready. But the previous generation was the R5 catch-up workload deployment (guests redeployed with `register` 14:53–14:55Z, onix-core `2a515eaa`). A rollback restores that generation's cohort document, and its nodes refuse the `register` client profile, so the runbook's reads failed. The rollback needs a previous generation with the same binding and the same cohort document |

Stopped-member latency, compared with R3. In the catch-up run's fault phase, with bd1 stopped,
writes took p50 743 ms and p90 1,289 ms (1,724 writes; R3: p50 4,551 ms, p90 7,860 ms). Reads took
p50 339 ms (R3: 2.2 s). The fault phase took 620 s (R3: 4,220 s). In the control phase with all
three up, writes took p50 461 ms. A stopped member now costs writes about 1.6× instead of about 7.5×.
This is the cohort comparison `bound-stopped-peer-send-rounds` asks for.

## Aspen findings

- (Fixed in R6 `249e20fe`, `fail-fast-leader-without-quorum`.) In `r5-20261201-majority-stop` the campaign stopped bd1 and a1-1, and the
  survivor, a3-1, was the leader. It accepted client writes it could not commit, and each waited for
  the 10 s request deadline and ended uncertain. The fault phase, planned as 5 s, lasted 100 s; the
  run had 25 uncertain outcomes (`history:bounds`). After both members restarted, no member was
  ready within 30 s and every final read failed. At R3 and R4 the survivor was a follower, and the
  same campaign recovered in seconds. Aspen R3's `reprobe-pending-raft-reads` lists this as a
  non-claim: a leader keeps its role without a quorum (no CheckQuorum), and a leader with 128
  pending reads refuses new ones.
- (Fixed in R6 `249e20fe`, `admit-snapshot-catch-up-heal-deadline`.) The snapshot catch-up campaign can never import: its member stays down for
  the whole fault phase (620 s here, driven by the more than 2,048 writes it needs). Its
  process-restart fault is admitted only with a heal deadline up to 120 s, and the importer denies a
  disruption beyond the declared deadline (`Fault`).
