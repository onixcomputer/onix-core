## ADDED Requirements

### Requirement: Measure a generation from the host itself

r[onix.britton-mac-pro.generation-bench] The Mac Pro MUST install a root-only `mac-pro-bench` command that creates its fixtures under `/var/lib/mac-pro-bench/fixtures` once, times a VP9 VA-API decode, an H.264 software decode, and a parallel SHA-256 of a 512 MiB fixture, and writes one JSON record naming the active generation and kernel under `/var/lib/mac-pro-bench/results`. It MUST write the record even when a step fails and MUST exit non-zero in that case. It MUST NOT install a timer or boot hook.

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
