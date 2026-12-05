## ADDED Requirements

### Requirement: Measure a generation from the host itself

r[onix.britton-mac-pro.generation-bench] The Mac Pro MUST install a root-only `mac-pro-bench` command that creates its fixtures under `/var/lib/mac-pro-bench/fixtures` once, times a VP9 VA-API decode, an H.264 software decode, and a parallel SHA-256 of a 512 MiB fixture, and writes one JSON record naming the active generation, kernel, and fixture set under `/var/lib/mac-pro-bench/results`, then prints per-measurement deltas against the newest record with the same fixture set. It MUST write the record even when a step fails and MUST exit non-zero in that case. It MUST NOT install a timer or run at boot; it MUST run once after a generation switch, watching `/nix/var/nix/profiles` for the new generation link, with a 20% regression gate against the newest same-fixture record; a regression MUST fail the switch unit and appear in the activation's failed-unit warning, but is not required to block the deployment.

#### Scenario: Record the active generation

- **GIVEN** the Mac Pro has booted generation N with the Apple GPU render node available
- **WHEN** an operator runs `mac-pro-bench` as root
- **THEN** `/var/lib/mac-pro-bench/results` gains a JSON file whose `generation` names generation N and `kernel` matches `uname -r`
- **AND** each measurement reports a positive millisecond value and return code 0

#### Scenario: Keep evidence when a decode fails

- **GIVEN** the VA-API decode cannot open the render node
- **WHEN** `mac-pro-bench` runs
- **THEN** the JSON record still lands with the failing return code
- **AND** the command exits non-zero

#### Scenario: Measure a switched generation automatically

- **GIVEN** the path unit for `/nix/var/nix/profiles` is active
- **WHEN** a Clan switch creates a new generation link
- **THEN** the switch service runs the bench once the system has settled
- **AND** a new JSON record names the switched generation

#### Scenario: Fail the switch run on a regression

- **GIVEN** the previous same-fixture record measured 1,000 ms for a step
- **WHEN** the switch service runs and the step measures 1,250 ms
- **THEN** `mac-pro-bench --gate 20` prints the delta and exits non-zero
- **AND** the failed unit appears in the activation's failed-units warning and remains visible in `systemctl --failed` and the next deployment's `PRE_FAILED` line
