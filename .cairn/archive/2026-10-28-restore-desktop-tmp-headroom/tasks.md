## Phase 1: Restore temporary storage

- [x] [serial] Confirm that the live temporary dataset quota, not pool capacity or snapshots, blocks Clan. r[onix.build_storage.tmp.quota]
- [x] [serial] Raise the live quota to 320 GiB without deleting temporary files and exercise directory creation and a fsynced file write/read. r[onix.build_storage.tmp.validation]

## Phase 2: Declare and enforce the bound

- [x] [serial] Set the Disko temporary quota to 320 GiB and enforce it for existing datasets during activation. r[onix.build_storage.tmp.quota]
- [x] [serial] Evaluate the machine's temporary quota and activation script, and validate the native Cairn change. r[onix.build_storage.tmp.activation]

## Phase 3: Verify the intended deployment

- [x] [serial] Retry `clan m u britton-desktop` without redirecting temporary storage, and record the deployment result and live quota. r[onix.build_storage.tmp.validation]

The quota repair is live and its evaluated activation script passed on the host. The full Clan deployment reached the system build but did not switch because of separate removed initrd options; see the design verification record.
