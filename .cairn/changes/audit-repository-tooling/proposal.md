## Why

The repository audit reproduced root pytest collecting Python's own tests through `.devenv/profile` and aborting with 30 collection errors. The developer `nix-prefetch-sri` helper does not reject HTTP error responses, and the Cairn quickstart still points at the obsolete lifecycle directory and a symlinked checkout rejected by `nix run path:`.

## What Changes

- Declare `tests/` as the maintained root Python test suite, keeping runtime-specific SearXNG tests in their existing flake checks.
- Remove root tests that only assert repository files or directories exist.
- Make `nix-prefetch-sri` fail on HTTP download errors while preserving successful and redirected downloads.
- Replace upmpdcli's unused plaintext MPD password setting with a runtime credential-file option, keeping passwords out of the Nix store and process arguments.
- Correct the existing Cairn quickstart and document the bounded root test command.
- Record any additional confirmed audit findings and their disposition without changing production hosts or unrelated work.

## Impact

- Scope: repository tooling, the upmpdcli MPD credential boundary, existing documentation, and this native Cairn change.
- Existing user changes, encrypted secrets, historical evidence, deployment state, and model services remain untouched.
- This change does not claim to complete the separate `make-repository-validation-authoritative` proposal or certify every machine/package/VM build.
