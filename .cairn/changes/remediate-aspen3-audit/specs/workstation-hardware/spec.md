## ADDED Requirements

### Requirement: Aspen3 runs no getty on its absent serial port

r[onix.aspen3.serial_console.no_getty] aspen3 MUST mask `serial-getty@ttyS0.service`. The GZ302 has no UART, so a getty started for the `console=ttyS0` kernel argument fails and restarts continuously.

#### Scenario: Generation activated after boot

- GIVEN aspen3 booted with `console=ttyS0,115200` on the kernel command line
- WHEN the new generation is active
- THEN `serial-getty@ttyS0.service` is masked and inactive
- AND agetty logs no `/dev/ttyS0: not a tty` lines
