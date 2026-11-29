## Context

The installed LibreWolf `mozilla.cfg` sets `privacy.sanitize.sanitizeOnShutdown` to true. Its comment explicitly instructs users to create exceptions for cookies they want to retain. The shared wrapper preserves those upstream defaults, but has no cookie/storage retention override. The user's report is the reproduction; no destructive before-fix restart of their profile is needed.

The wrapper converts `settings` to enterprise `Preferences` with `Status = "default"`. Reuse that path and the existing typed Nickel source of truth. The available Nix language server found no references to the `options.librewolf` declaration; no existing option is renamed or removed.

## Decisions

1. Add `session.clearCookiesAndStorageOnShutdown = false` to `librewolf.ncl`. Map it to `privacy.clearOnShutdown.cookies`, `privacy.clearOnShutdown.offlineApps`, and `privacy.clearOnShutdown_v2.cookiesAndStorage`. Keep old and current cleanup categories aligned through preference migrations.
2. Leave the master sanitizer and every other cleanup category unchanged. Do not change cookie partitioning, private browsing, session-cookie semantics, password storage, or session restoration. Sites can still expire or revoke their own logins.
3. Test consumer-visible persistence with the real wrapped executable, a temporary browser home/profile, a loopback HTTP origin, a persistent cookie, local storage, and graceful browser shutdown. Disable Marionette's recommended test preferences so automation does not silently repair the setting under test.
4. Use LibreWolf's documented XDG `librewolf/librewolf/librewolf.overrides.cfg` for the installed browser's immediate local repair. Do not activate unrelated NixOS or Home Manager changes or inspect account cookies/passwords.

## Verification Plan

- Run the focused `librewolf-session-persistence` flake check against the managed browser.
- Run the same isolated restart scenario against the installed browser with the live local override.
- Evaluate the shared settings for the desktop and Aspen3, retaining their existing search policies.
- Run proposal, design, and tasks gates and canonical Cairn validation; retain exact results here.

## Verification Results

- Installed LibreWolf 159.0.1-1 passed the final real-browser restart regression with the local override: one test passed in 5.865 seconds. The browser quit cleanly between writes and reads; both the persistent cookie and local storage survived. The final harness isolates HOME, all XDG state directories, and MOZ_HOME, and skips discovery runs without an explicitly supplied browser executable.
- The override is `/home/brittonr/.config/librewolf/librewolf/librewolf.overrides.cfg` and sets only the three cookie/storage cleanup defaults. No system or Home Manager activation was attempted, and no real profile was opened by verification.
- Proposal, design, and tasks Cairn gates passed with no structural issues. The tasks gate permits unchecked work and does not prove the blocked managed-package build succeeded; the change remains active with that verification task open.
- Nickel 1.18.0 successfully exported the entire updated LibreWolf configuration; `session.clearCookiesAndStorageOnShutdown` is false. Both edited Nix files passed `nix-instantiate --parse`.
- Full desktop evaluation and the canonical `nix run path:/home/brittonr/git/OnixResearch/cairn#cairn -- validate ...` each timed out after 180 seconds without completing. A read-only desktop evaluation isolated the missing `/nix/store/y4xr2db16pdm9dafapn8d4w27fzj8jcz-nix-wasm-plugins-preinitialized.drv` prerequisite. Store diagnostics also showed many daemon processes waiting on store write locks; no unrelated Nix processes were stopped.
- The installed `cairn validate` with the canonical explicit policy passed: 47 active changes, no issues or findings. The canonical Nix launcher did not complete, so its validation is not claimed.
- The focused `librewolf-session-persistence` Nix build also timed out after 45 seconds in the same environment. The regression itself passed against the installed browser, but the new managed-package check remains unbuilt; keep this change active until that environmental prerequisite is available.
