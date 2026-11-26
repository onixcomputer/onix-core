## Phase 1: Repair cookie and storage retention

- [x] [serial] Declare the targeted retention setting in Nickel and apply it to the legacy and current managed cleanup preferences. r[onix.librewolf.session.retention]
- [x] [serial] Add an isolated real-browser regression check for a persistent cookie and local storage across clean restarts. r[onix.librewolf.session.retention]

## Phase 2: Verify and repair the installed browser

- [ ] [serial] Build and run the focused managed-browser persistence check and evaluate the shared desktop/Aspen3 settings. r[onix.librewolf.session.retention]

Blocked: full evaluation needs the unavailable `nix-wasm-plugins-preinitialized.drv`; normal evaluation timed out after 180 seconds. The Nickel contract and both edited Nix files validate, and the installed browser passed the isolated restart check. No managed-package build or desktop/Aspen3 evaluation success is claimed.

- [x] [serial] Apply the targeted local override and verify the installed browser retains synthetic login state without touching the user's profile. r[onix.librewolf.session.retention] r[onix.librewolf.session.privacy]
- [x] [serial] Record observed results and run the native Cairn gates and validation. r[onix.librewolf.session.retention] r[onix.librewolf.session.privacy]
