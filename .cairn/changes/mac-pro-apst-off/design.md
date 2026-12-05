# Design

## Decision

Add the parameter via `boot.kernelParams`; it applies when `nvme_core` probes
the controller at boot.

## Measured

64 KiB O_DIRECT read, medians over three rotations: back-to-back 167 us,
20 ms idle 248 us, 150 ms idle 892 us. The delta is an APST exit; the
driver rejects runtime `Set Features 0x0C` with EPERM, so boot-time
configuration is the only route.

## Risks

- The parameter cannot be live-verified without a reboot; the generation's
  kernel-params file is verified now and the behavioral check happens at the
  next boot.
- APST off raises idle power slightly on the NVMe; rollback is the previous
  generation.
