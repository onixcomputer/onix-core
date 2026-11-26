## ADDED Requirements

### Requirement: Temporary scratch storage has an enforced quota

r[onix.build_storage.tmp.quota] `britton-desktop` MUST declare a 320 GiB quota for the ZFS dataset mounted at `/tmp` and MUST apply that quota to an existing dataset during activation without deleting its contents or changing its mount.

#### Scenario: Existing temporary dataset

r[onix.build_storage.tmp.activation]
- GIVEN `datapool/tmp` exists and is mounted at `/tmp`
- WHEN the machine configuration activates
- THEN the dataset quota is 320 GiB
- AND its existing files and mount remain intact

#### Scenario: Clan creates temporary state after quota recovery

r[onix.build_storage.tmp.validation]
- GIVEN the dataset has available space below its quota
- WHEN Clan creates its temporary directory on `/tmp`
- THEN directory and file creation succeed without redirecting `TMPDIR`
- AND runtime validation records the deployment result and the live dataset quota
