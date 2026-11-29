## Context

A root `python3 -m pytest --collect-only -q` entered `.devenv/profile/lib/python3.14/idlelib/idle_test`, collected 19 third-party tests and aborted with 30 collection errors and an unexpected `SystemExit`. The configured `norecursedirs` replaces pytest's hidden-directory exclusions and does not declare a maintained test root. SearXNG's three Python test files require patched package runtimes and are already executed by `flake-outputs/_searxng-checks.nix`.

## Decisions

1. Set pytest's root `testpaths` to `tests/`. Retain explicit exclusions for generated and secret trees when callers deliberately select a broader directory, including pytest's hidden-directory boundary. Do not add skip-on-import fallbacks or drop the packaged SearXNG checks.
2. Delete the three file/directory-existence assertions in `tests/test_smoke.py`; they do not exercise consumer behavior. Keep the real Tailscale/OpenSSH boundary tests.
3. Add curl's HTTP failure and diagnostic flags to the existing prefetch helper. Its existing `writeShellApplication` pipefail semantics propagate download failures; no retries, new abstraction, or exported API are needed.
4. Update existing documentation to use `.cairn/` and `/home/brittonr/git/OnixResearch/cairn`. State which checks the root pytest command does and does not run.
5. Preserve all pre-existing worktree changes and avoid production deployment, secret access, historical-artifact rewrites, and bulk formatting.
6. Replace `mpdPassword` with `mpdPasswordFile` in the upmpdcli schema. No inventory caller sets the old field. Use systemd `LoadCredential` and a mode-0600 config under a mode-0700 runtime directory; append the credential bytes at service startup without putting them in shell arguments or environment variables. Preserve the existing store-backed config when authentication is not configured. Reject the removed plaintext setting and non-runtime credential paths rather than silently ignoring them.

## Verification

- Re-run root pytest from the real checkout with existing `.pi/worktrees` and `.devenv/profile` present; it must collect only maintained root tests and execute them successfully.
- Run the actual prefetch helper against a loopback HTTP server serving known bytes, a redirect, and an HTTP error. Compare the successful hash to a locally computed SHA-256 and require a nonzero error exit.
- Evaluate the actual upmpdcli module with a synthetic password before the change, realize only its configuration derivation, and verify the canary is world-readable. After the change, run the actual generated startup script with isolated runtime/credential directories, check password bytes and mode 0600, and verify missing credentials and unsafe settings fail. Do not build or start the audio service.
- Run focused Nix/tool checks and native Cairn validation and proposal/design/tasks gates. Record limits rather than claiming full-fleet validation.

## Audit boundaries

Independent read-only slices inspect flake/inventory wiring, operational scripts, and service credential/listener boundaries. Additional source changes require concrete failure evidence and a safe isolated verification path; otherwise findings remain explicitly documented risks.

## Observed audit results (2026-10-23)

- Root pytest: the failing baseline entered `.devenv/profile` and aborted with 30 collection errors; the corrected root command executed all 31 maintained behavioral tests successfully with the existing development environment and agent worktrees present.
- HTTP prefetch: the original built helper exited 0 for synthetic HTTP 404 and 500 error pages. The rebuilt production helper preserved the known SHA-256 on HTTP 200 and redirects, and returned exit 22 with curl diagnostics on 404 and 500. Hash output on a failed pipeline is not a successful result; callers must check exit status.
- MPD credential storage: the pre-change module generated a mode-0444 Nix-store config containing a synthetic password. After the change, the actual generated startup script wrote a mode-0600 runtime config, preserved literal shell-special password bytes, kept the base store config password-free, logged no password, and returned exit 1 for a missing credential. Module evaluation rejected the removed plaintext setting and relative/store credential paths, and retained a store-backed unauthenticated config.
- The permanent `checks.x86_64-linux.upmpdcli-mpd-credentials` derivation passed using the production module and startup script, checking private permissions, literal password rendering, absence from output, and missing-credential rejection. A separate throwaway smoke executed the generated script outside the regression check. Neither started an audio service.
- `deadnix --fail` and `statix check` passed on the three changed Nix implementation/check files. Language-server diagnostics reported no issues for the edited service and check modules. The integrated regression block was formatted with nixfmt.
- Direct directory reads disproved the suggested missing `borgbackup-extras` and `matrix-synapse-cf` modules. Actual `dumbpipe listen-tcp --help` disproved the suggested invalid `--ipv4-addr` flag. Strict-mode preferences alone were not accepted as defects, and recorded DeepSeek execution scripts were not rewritten.
- EnvironmentFile-based credentials and GPU service privileges remain threat-model/runtime-review concerns, not confirmed vulnerabilities from this audit. They were not changed on the basis of generic hardening advice.

## Verification limits and environment observations

- No production deployments, secret decryption, audio/model service starts, full-fleet builds, or NixOS VM tests were performed. Only the root suite, focused credential check, and explicit local smoke paths are claimed.
- The initial helper build hit the configured gRPC remote-builder hook's `File name too long` lock-file error. Using `--builders ""` built the focused artifacts locally without changing builder configuration.
- The helper's existing stock-Nix dependency emitted `wasm-builtin` and gRPC plugin-version warnings while running hash commands; hash values and failure exit statuses were still verified. This audit did not change global Nix/plugin configuration.
- Focused flake evaluation emitted unmatched-tag warnings for optional hardware/service roles. Those definitions were not deleted without evidence that the optional roles are obsolete.
- The broader, existing `make-repository-validation-authoritative` change remains separate. The documented `validate` wrapper still formats files and runs pre-commit rather than claiming a complete non-mutating test graph.
