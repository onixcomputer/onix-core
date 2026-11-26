## Why

Refresh the repository's moving dependency inputs without discarding compatibility pins or mixing dependency maintenance with machine deployment.

## What Changes

- Refresh `flake.lock` from the existing input declarations.
- Refresh the standalone DGX development environment's `devenv.lock` against the same repository inputs.
- Retain exact revisions and release tags in `flake.nix`, including the deployed Herdr relay, admitted Qwen build, native Spark cohort, Nix fork's compatible nixpkgs, and Bun's `multiverse.lock` constraint.
- Migrate removed scheduler, language-server, and initrd interfaces, and refresh Grafana's version-bound email manifest without weakening its integrity checks.
- Publish the operator-approved Penpot Desktop 1.0.1/Electron 45 package-only change in onixpkgs and refresh both consumer locks, instead of permitting its former EOL Electron 42 dependency.
- Record the changed input identities, evaluated consumers, exercised runtime paths, and any pre-existing verification failures.

## Impact

- Root dependency locks and required consumer migrations, plus the explicitly approved package-only onixpkgs publication. Unrelated pending work remains outside the change.
- No machine activation, service restart, secret regeneration, account enrollment, or changes to existing staged work.
- Verification uses read-only fleet evaluation, selected repository checks, and a real local development-tool smoke run.

## Affected Specs

- `dependency-maintenance`: reproducible lock refreshes that preserve reviewed compatibility boundaries and report exercised verification.
