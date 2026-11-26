## Why

The operator stopped `scx.service` while investigating recurring network drops on britton-desktop. Two previous boots logged `pick_task_scx` warnings in `irq/49-enp13s0`; causation is not proven. The requested Clan update would otherwise restore the enabled SCX service and invalidate that isolation step.

## What Changes

- Keep britton-desktop on the stock scheduler through deployments and boots with `services.scx-loader.enable = false` (migrated from `services.scx.enable` during the dependency refresh).
- Deploy the current checkout with `clan m u britton-desktop` without changing flake input pins.
- Leave other hosts, threaded interrupts, DHCP ownership, and Prometheus discovery unchanged.

## Impact

- `machines/britton-desktop/configuration.nix`: host-scoped override of the shared perf-tuning default.
- Verification: evaluate the host override and an unchanged perf-tuning host, deploy through Clan, then check activation, scheduler state, and real network traffic.
- A newer installed kernel requires a separate reboot; this change does not reboot the workstation or claim the intermittent outage is fixed.

## Affected Specs

- `workstation-scheduling`: new desktop stock-scheduler requirement.
