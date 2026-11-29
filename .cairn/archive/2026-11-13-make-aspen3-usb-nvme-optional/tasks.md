## Phase 1: Establish the boundary

- [x] [serial] Identify automatic mount pulls, boot directory creation and compiler-cache startup without touching the unrecovered filesystem. r[onix.aspen3.nvme.optional] r[onix.aspen3.nvme.fail_closed]

## Phase 2: Implement optional storage

- [x] [serial] Introduce the manual-only mount/target and bound consumer lifecycle, retaining device identity and shutdown ordering. r[onix.aspen3.nvme.optional] r[onix.aspen3.nvme.lifecycle]
- [x] [serial] Move external directory initialization behind a real mounted-UUID/write-state guard without changing other hosts' directory policy. r[onix.aspen3.nvme.fail_closed]
- [x] [serial] Make real compiler execution independent of an inactive managed Kache daemon while retaining Cargo contracts. r[onix.aspen3.nvme.cache_optional]

## Phase 3: Verify and activate

- [x] [serial] Exercise absent, wrong, read-only and present storage plus offline generation activation, stop/loss propagation and uncached compilation in isolated runtime checks. The production-module VM passed at `/nix/store/svn2giyyvz87wij0j1rarn686plnd5yg-vm-test-run-aspen3-optional-nvme`; see verification.json. r[onix.aspen3.nvme.fail_closed] r[onix.aspen3.nvme.lifecycle] r[onix.aspen3.nvme.cache_optional]
- [x] [serial] Evaluate the affected real configurations, update operator instructions and validate native lifecycle artifacts. Aspen3's full generation built, Aspen1/desktop startup policy is unchanged, and canonical-policy Cairn proposal/design gates and repository validation passed using the installed executable. r[onix.aspen3.nvme.optional]
- [x] [serial] Review the actual activation plan, obtain exact approval and verify the deployed optional/offline state without mounting or repairing the SSD. The approved generation is selected and running, all six consumers and the target are inactive, the boot dependency graph excludes storage, and real uncached compilation as brittonr passed. The first switch's unloaded-unit failure was resolved with a temporary D-Bus reference, not a mount; see verification.json. r[onix.aspen3.nvme.optional]
