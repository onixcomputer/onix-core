## Phase 1: Preserve the isolation state

- [x] [serial] Disable SCX only in britton-desktop's machine configuration and evaluate desktop and aspen3 scheduler selection. r[onix.workstation_scheduling.desktop_stock]
- [x] [serial] Pass the Cairn proposal, design, and tasks gates and repository validation. r[onix.workstation_scheduling.desktop_stock]

## Phase 2: Deploy and exercise the host

- [x] [serial] Resolve the observed DisplayLink, evdi certificate, pyopenjtalk-plus, Calibre speech binding and shared-fixture race, and Tenstorrent packaging blockers without dropping packages or disabling behavioral checks. r[onix.workstation_scheduling.desktop_stock]
- [x] [serial] Run `clan m u britton-desktop` against the current checkout and record the activation result. r[onix.workstation_scheduling.desktop_stock]
- [x] [serial] Verify the activated generation, disabled sched_ext state, and real router, internet, DNS, and HTTPS traffic; record any pre-existing or newly observed failures. r[onix.workstation_scheduling.desktop_stock]
