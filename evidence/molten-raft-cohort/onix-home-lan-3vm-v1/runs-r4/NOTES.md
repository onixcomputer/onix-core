# Operator notes: Molten cohort campaign runs at Aspen R4 (`onix-home-lan-3vm-v1`)

These runs are a record, not evidence. The vm-power-loss run exposed one more Aspen defect (see
"Aspen findings"): a power cut right after a node start left records that denied every later
start. Aspen R5 fixes it, so the production evidence runs at R5 and no R4 run enters an evidence
bundle. Every run is kept whatever its outcome. The R2 and R3 runs are a record too
(`runs-r2/NOTES.md`, `runs-r3/NOTES.md`).

## Deployment during these runs

- Aspen R4 `fa29cc29c6428e94bdf85681360a2698592b8e13`: runtime binding
  `/nix/store/ric5kymk415h5scx8ryfsv81h195g0j4-molten-node-source-binding-v2`
  (`binding.json` `blake3:50052640…96`, executable `blake3:f0680ddd…a9`), 156 MiB.
- Attestation `/nix/store/ddiap6gv14cidmb3jlz5gq3l0pwmqlr6-molten-node-source-binding-v2-attestation`,
  built on leviathan (40 min) and signed there with `molten-source-signer-1` together with the
  binding. It was verified there with `molten source-binding verify-attestation --rebuild`
  (bit-identical): `verification-20261201T101746Z.preserves`, `provenance_ref`
  `blake3:cd05a06b…34`, `verification_ref` `blake3:67f6812e…ee`. The binding was copied to
  britton-desktop and carries the same signature.
- Cohort document `/nix/store/ffpmqihsrbpazlaabq2yhrdnaild3lhg-molten-raft-cohort.json`
  (`blake3:18767fa5…71`), the `register` workload.
- onix-core `498ee7a1` (repin to R4) and `5a4c9712` (R4 campaign selections, run prefix
  `r4-20261201`). Hosts deployed 10:26–10:33Z. britton-desktop used `--build-host
  brittonr@britton-desktop`, because root on the desktop cannot fetch the private cargo git
  inputs an evaluation now needs; aspen1 and aspen3 already name that build host. Each host pins
  its guest's R4 toplevel (`wylgcvy1…` bd1, `h8qwpdbg…` a1-1, `ahvavkll…` a3-1). Guests deployed
  10:32–10:35Z; each carries the binding's `molten-source-signer-1` signature.
- After the guest deploys, every member's coordination unit failed at start, restarting every
  5 s: `live Raft startup effect apply-committed failed: … unadmitted registry command`. The
  ledger still held the R3 snapshot catch-up run's committed commands, which the `register`
  workload does not admit. Reset `r4-01-after-deploy` (10:35:56Z) wiped all three members
  together, and every member reported ready. A workload change needs this reset, as the R3
  switch to the catch-up workload did.
- Guests at `172.16.{0,1,2}.21`; controller brittonr on britton-desktop with RAM copies of the
  client key and the coordination operator key (`/run/user/1555/molten-controller`).

## Runs

| run | when (UTC) | outcome | note |
|---|---|---|---|
| `r4-20261201-no-fault` | 10:36 | bounded-live-valid, checker valid | |
| `r4-20261201-temporary-partition` | 10:37 | bounded-live-valid, checker valid | |
| `r4-20261201-process-restart` | 10:37 | bounded-live-valid, checker valid | |
| `r4-20261201-majority-stop` | 10:38 | bounded-live-valid, checker valid | |
| `r4-20261201-vm-reboot` | 10:39 | bounded-live-valid, checker valid | |
| `r4-20261201-vm-power-loss` | 10:40 | incomplete, checker valid | the cut came about 35 s after bd1's node start (see Aspen findings); bd1's node restart was denied, so its coordination never returned |
| `r4-20261201-stale-epoch-replay` | 10:48 | incomplete | `replay:failover-not-in-later-term`: bd1 did not lead at capture after the `LEADER_FIRST` reset |
| `r4-20261201-membership-probes` | 10:48 | bounded-live-valid | |

No soak ran at R4, because R5 had to replace the binary. Instead, `preflight-sampler.sh` sampled
every member every 30 s from 10:50Z to 14:10Z (`preflight/samples.jsonl`, 1,176 samples, informal,
not evidence). The coordination process changed only at the 12:00Z grant renewal, on all three
members. The node daemons kept one process each throughout. Coordination memory peaked at 8.9 MB
(bd1), 19.6 MB (a1-1, up to 7 tasks) and 9.2 MB (a3-1). The coordination redb never exceeded
548,864 bytes.

## Operator steps

- `operator-steps/r4-reincarnate-bd1-node-root.jsonl` (10:46:51Z): after the R4 power-loss run, every
  start of molten-vm-bd1's node was denied by the unclean-run classification because its lock and
  startup records were empty. Its node root was moved aside whole
  (`/var/lib/molten.r4-torn-startup-records-20261201T104651Z` on the guest), the module
  initialised a fresh root, and the coordination units were started again (10:47:21Z).
  The node root also holds the member's Raft state, so moving it aside without a reset of all three
  members would be a subset disk loss. It was not one here. Reset `r4-08` had already wiped all
  three members at 10:42:38Z, and bd1's coordination never started between that wipe and 10:47:21Z,
  because its dependency, the node unit, was denied. The moved-aside root's `ledger/coordination` is
  empty. From 10:47:21Z to 10:48:03Z, when reset `r4-09` wiped all three again, bd1 ran as a member
  that had not run since the r4-08 wipe: it lagged and had no log or vote to forget. No campaign ran
  in that window.
  The R5 handbook step masks the coordination units before the move.

## Aspen findings

- (Fixed in Aspen R5 `b7916887`, `publish-node-state-records-durably`.) The vm-power-loss cut came about 35 s
  after molten-vm-bd1's node start (10:39:25Z boot after the vm-reboot run, records written
  10:39:32Z). `control/node.lock.preserves`, `control/service/service.lock.preserves` and two import
  receipts were left empty: the daemon writes them in place without synchronization, and ext4
  writes dirty data back after about 30 s. Every later start was denied: `previous startup has no
  clean shutdown receipt (unclean-run classification denied …: startup-run-bound … service-lock-bound
  … adapter-crash-classes-known: … Unexpected(Eof))`. The unit restarted every 5 s, and
  bd1's coordination, which depends on it, never started. At R3 the same campaign passed because
  its cut came 2.5 min after the node start. R3's torn ledger members (04:55Z) were still in the root
  and never re-imported: R4's startup ref differs from R3's.
