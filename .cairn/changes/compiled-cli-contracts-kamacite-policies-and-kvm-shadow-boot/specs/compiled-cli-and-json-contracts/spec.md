## ADDED Requirements

### Requirement: Build-time verification checks every systemd ExecStart and Nushell script against locked cross-repo CLI contracts
r[onix.contracts.build_time_execstart_and_nu_cli_gate] `onix-core` MUST enforce a build-time cross-repo CLI contract verification gate (wired into `onixos/tests.ncl` and `nix flake check`) that parses every systemd unit `ExecStart*` directive and every generated `.nu` script invocation (using Nushell AST extraction) across `onixos/services/*.ncl` and `onixos/dag/*.ncl` and validates all invocations of `mantle`, `molten`, `onix`, and `kiln-fleet` against locked CLI contract manifests pinned under `onixos/contracts/cli/`. Any reference to a nonexistent executable (such as `mantled`), unknown subcommand, nonexistent flag (such as `--manifest` or `--plan-id`), or invalid flag arity MUST fail the build immediately.

#### Scenario: Valid OnixOS service ExecStart directives and .nu scripts pass the build-time CLI contract gate
- GIVEN all generated systemd units and `.nu` scripts for `mantle-fleet`, `mantle-daemon`, `onixos-gc`, `onixos-converged`, `fleet-rising-tide.ncl`, `tern-remote`, and `onixos-rescue-iroh`
- WHEN the build-time CLI contract verifier checks every parsed `ExecStart*` and `.nu` command invocation against the pinned `mantle`, `molten`, `onix`, and `kiln-fleet` contract manifests
- THEN verification MUST exit 0 and emit a contract-coverage receipt listing all validated binaries, subcommands, and flags.

#### Scenario: Nonexistent binary or unknown flag fails evaluation at build time
- GIVEN negative fixtures invoking `mantled`, `mantle serve --manifest /tmp/x`, or `molten mantle-coord --plan-id foo` inside either a systemd `ExecStart` or an embedded `.nu` script
- WHEN the build-time CLI contract verifier runs
- THEN the build MUST fail closed with a non-zero exit code identifying the exact unit/script path, offending binary/flag token, and locked contract version.

### Requirement: Cross-repo JSON/Preserves payloads and b3: digests are validated against locked producer schemas at build time
r[onix.contracts.locked_cross_repo_json_and_digest_schema_check] The build-time contract gate MUST validate all JSON/Preserves policy files, DAG step payloads, and `.nu` JSON field accesses produced by `onix-core` against the locked JSON/Preserves schemas exported by `mantle`, `molten`, `onix`, and `kiln-fleet`. It MUST verify that every locked contract manifest digest matches the pinned flake input revision and MUST reject `b3:` digest mismatches (including double `b3:b3:` prefixes, uppercase hex, truncated digests, or mismatched prefix expectations between producer and consumer) at build time.

#### Scenario: Generated policy payloads and Nu field accesses match locked producer schemas
- GIVEN generated policy files and `.nu` JSON extraction pipelines (including `onixos-mantle-gc.nu` reading `molten mantle-coord` outputs and `fleet-rising-tide.ncl` DAG receipts)
- WHEN the build-time schema verifier checks payload structures and `b3:` digest conventions against pinned `mantle`, `molten`, `onix`, and `kiln-fleet` contracts
- THEN all schema fields and digest encodings MUST verify with zero mismatches.

#### Scenario: Digest prefix mismatch or stale upstream contract manifest fails the build gate
- GIVEN a negative fixture emitting a double-prefixed `b3:b3:<hex>` digest, accessing a nonexistent JSON field on `molten mantle-coord` output, or referencing a stale `molten-cli-contract.v1.json` whose digest does not match the pinned flake input
- WHEN the build-time contract gate executes
- THEN verification MUST fail closed before any host image or closure build proceeds.
