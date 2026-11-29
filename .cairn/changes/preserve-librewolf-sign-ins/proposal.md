## Why

LibreWolf signs out of every site after it closes. Its packaged defaults enable shutdown sanitization and clear cookies and site storage, while the shared managed browser configuration does not override those categories.

## What Changes

- Declare cookie and site-storage retention in the existing LibreWolf Nickel configuration and feed it into the managed browser's preference policy.
- Cover both the legacy cleanup preferences and the current combined cookies-and-storage preference, without disabling other shutdown cleanup.
- Add a regression check that writes a persistent login cookie and local storage in the real managed browser, quits cleanly, and verifies both after reopening the same isolated profile.
- Apply the same targeted preferences to the local LibreWolf override file so the installed browser is repaired without an unrelated system deployment.

## Impact

- **Files**: `inventory/home-profiles/brittonr/noctalia/{librewolf.ncl,firefox.nix}`, `flake-outputs/_home-manager-checks.nix`, and `tests/test_librewolf_session_persistence.py`.
- **Scope**: The shared managed LibreWolf profile. Private browsing, tracking protection, telemetry, extensions, search configuration, and unrelated cleanup categories stay unchanged.
- **Tradeoff**: Normal-window cookies and site storage persist on disk until expiration or explicit removal. Already-deleted login state cannot be recovered.
- **Verification**: Build the managed browser and focused restart check, exercise the installed browser with the local override in an isolated profile, and run the native Cairn gates and validation. No real account credentials or browsing data are used by the checks.
