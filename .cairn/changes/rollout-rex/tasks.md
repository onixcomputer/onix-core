## Phase 1: Configure Rex

- [x] [serial] Pin upstream Rex and configure Linux personal servers without new network listeners. r[onix.rex.personal-server]
- [x] [serial] Configure the login-independent Mac CLI and server. r[onix.rex.mac-server]
- [x] [serial] Prepare a dedicated non-root server for the root-only Mac Pro. r[onix.rex.restricted-server]

## Phase 2: Verify and activate

- [x] [serial] Verify Rex through SSH on the desktop, all three Aspens, and the three reachable Molten guests. r[onix.rex.personal-server]
- [ ] [serial] Realize the native Spark generations and activate them only if the protected workload checks pass. r[onix.rex.personal-server]
- [ ] [serial] Activate the Mac Pro configuration and prove Rex terminals run unprivileged. r[onix.rex.restricted-server]
- [ ] [serial] Roll out to the other NixOS hosts when they are reachable. r[onix.rex.personal-server]
- [ ] [serial] Activate the Mac launchd job, install the signed native app, and verify that they work together. r[onix.rex.mac-server]
