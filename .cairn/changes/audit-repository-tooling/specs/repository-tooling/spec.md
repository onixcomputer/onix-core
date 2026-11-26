# Repository tooling audit

## Purpose

Make the audited local tooling deterministic and fail correctly while preserving unrelated work and distinguishing verification from untested coverage.

## ADDED Requirements

### Requirement: Maintained root Python discovery

r[onix.audit.root_tests] Root pytest MUST discover only the maintained `tests/` suite by default, MUST NOT recurse into ignored worktrees or development-environment dependencies, and MUST retain consumer-behavior tests rather than repository-file-existence assertions. Runtime-specific package tests MUST remain in their existing dedicated checks.

#### Scenario: Generated environments and worktrees are present

r[onix.audit.root_tests.generated]
- GIVEN the checkout contains `.devenv/profile` and `.pi/worktrees`
- WHEN `python3 -m pytest -q` runs at the repository root
- THEN it runs the maintained root tests exactly once
- AND it does not import tests from those generated or ignored trees

### Requirement: HTTP failures are download failures

r[onix.audit.prefetch] `nix-prefetch-sri` MUST return a nonzero exit status for failed HTTP downloads instead of successfully returning the hash of an HTTP error page, and MUST preserve correct hashes for successful and redirected responses.

#### Scenario: Failed HTTP response

r[onix.audit.prefetch.error]
- GIVEN a URL responds with HTTP 404 or 500
- WHEN the developer prefetch helper runs
- THEN the command exits unsuccessfully and reports the download failure

#### Scenario: Successful redirected response

r[onix.audit.prefetch.redirect]
- GIVEN a URL redirects to a successful response containing known bytes
- WHEN the developer prefetch helper runs
- THEN it succeeds with those bytes' SHA-256 SRI hash

### Requirement: Accurate tooling documentation

r[onix.audit.documentation] Existing tooling documentation MUST name `.cairn/`, the canonical non-symlinked Cairn source checkout, and the distinction between root tests and packaged runtime checks.

#### Scenario: Developer follows local validation documentation

r[onix.audit.documentation.local]
- GIVEN a developer uses the documented root test and Cairn validation commands
- WHEN the commands are run from the checkout
- THEN they address the maintained test suite and native lifecycle layout without relying on the rejected symlinked source path

### Requirement: Evidence-bounded cleanup

r[onix.audit.evidence] Audit fixes MUST have concrete source or runtime evidence and focused post-change verification. The audit MUST preserve pre-existing changes and MUST record material unverified areas without claiming production deployment or complete fleet validation.

#### Scenario: Audit findings are delivered

r[onix.audit.evidence.delivery]
- GIVEN independent audit slices and focused checks have completed
- WHEN findings and fixes are recorded
- THEN confirmed fixes, deferred risks, and verification limits are distinguished
- AND unrelated work and production state remain unchanged

### Requirement: MPD credentials stay out of immutable artifacts

r[onix.audit.mpd_credentials] upmpdcli MUST accept MPD authentication through a runtime credential file rather than a plaintext Nix setting. Password bytes MUST NOT be embedded in Nix-store configuration, startup arguments, or exported environment variables. The generated authenticated configuration MUST be private to the service, and the unauthenticated default MUST retain its existing store-backed configuration behavior.

#### Scenario: Authenticated MPD configuration

r[onix.audit.mpd_credentials.runtime]
- GIVEN `mpdPasswordFile` names a runtime secret file
- WHEN upmpdcli prepares its configuration
- THEN systemd supplies the file through `LoadCredential`
- AND startup appends its bytes to a mode-0600 configuration inside a mode-0700 runtime directory
- AND no password bytes are embedded in the base store configuration or command line

#### Scenario: Removed or unsafe secret settings

r[onix.audit.mpd_credentials.reject]
- GIVEN the removed plaintext setting, a relative credential path, or a Nix-store credential path
- WHEN the service configuration is evaluated
- THEN activation assertions reject the setting with an actionable error

#### Scenario: Missing runtime credential

r[onix.audit.mpd_credentials.missing]
- GIVEN MPD authentication is configured but the credential is unavailable
- WHEN startup prepares the authenticated configuration
- THEN startup fails instead of launching without the password
