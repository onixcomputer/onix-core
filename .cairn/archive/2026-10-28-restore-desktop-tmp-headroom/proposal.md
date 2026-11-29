## Why

`clan m u britton-desktop` failed while creating a temporary directory because `datapool/tmp`, mounted at `/tmp`, exhausted its live 258 GiB quota. The pool still had approximately 581 GiB available. The dataset had no snapshot usage; its live contents consumed the quota. The declared installation quota was 250 GiB.

## What Changes

- Set the declared temporary dataset quota to 320 GiB.
- Apply that same quota to the existing dataset during machine activation, following the existing build-storage quota enforcement pattern.
- Preserve all temporary files and the existing boot cleanup and age-based retention policies.

## Impact

- **Scope**: `machines/britton-desktop/disko.nix`, `machines/britton-desktop/build-storage.nix`, and the build-storage requirements.
- **Risk**: The higher quota permits additional pool consumption but retains a finite bound. It does not reserve or immediately allocate that space.
- **Rollback**: Lower the live and declared quota only after current dataset usage fits below the desired bound; do not delete user files to force rollback.
- **Verification**: Check evaluated quotas and activation, validate Cairn artifacts, exercise real temporary directory and file creation, and retry the intended Clan deployment.
