## Phase 1: Establish policy and scope

- [x] [serial] Inventory configured and live backup layers, measure storage pressure, and obtain the user's explicit lean-snapshot choice with a repository-only boundary. r[onix.backup.scope] r[onix.backup.aspen3_snapshots] r[onix.backup.boundary]

## Phase 2: Implement the selected policy

- [x] [serial] Exclude canonical/variant Cargo output and valid tagged caches from general Borg jobs without excluding untagged source/data. r[onix.backup.scope]
- [x] [serial] Configure Aspen3 for 0 frequent, 8 hourly, 7 daily, 4 weekly and 1 monthly snapshots without changing dataset selection or other hosts. r[onix.backup.aspen3_snapshots]

## Phase 3: Verify repository-only behavior

- [x] [serial] Evaluate affected real machine jobs/timers and unchanged off-machine recovery settings; run an isolated real Borg create/list/extract check covering cache boundaries and retained source bytes. All five general clients, Aspen3's disabled frequent timer and keep=8 hourly unit, unchanged desktop/Radicle policies and the Borg byte-round-trip passed; see verification.json. r[onix.backup.scope] r[onix.backup.aspen3_snapshots] r[onix.backup.boundary]
- [x] [serial] Update operator documentation and record verification, authorization, pre-existing failures and no-deployment/no-deletion limits; pass native lifecycle gates and validation. README.md and verification.json retain the repository-only boundary and observed failures; lifecycle receipts accompany the evidence. r[onix.backup.boundary]
