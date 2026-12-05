## ADDED Requirements

### Requirement: The internal NVMe does not enter deep APST states

r[onix.britton-mac-pro.apst-off] The Mac Pro kernel command line MUST include `nvme_core.default_ps_max_latency_us=0`, so the internal Apple NVMe keeps APST disabled and idle-then-read latency does not pay a ~0.7 ms power-state exit.

#### Scenario: Idle read after boot

- **GIVEN** a boot from the qualified generation after an idle period
- **WHEN** the operator issues a 64 KiB O_DIRECT read on the internal NVMe
- **THEN** its latency stays at the back-to-back level instead of paying the
  APST exit, and `/proc/cmdline` carries the parameter
