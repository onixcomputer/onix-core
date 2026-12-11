## Phase 1: Implement

- [x] [serial] Open the Grafana, Loki, Prometheus, exporter and Lemonade API ports only on the Tailscale interface. r[onix.network.tailnet_only_services]
- [x] [serial] Run `nvidia-smi` in the Kiln fleet pressure probe only when the target has an NVIDIA PCI function. r[onix.kiln_fleet.pressure_probe.gpu_presence]
- [x] [serial] Mask `serial-getty@ttyS0` on aspen3. r[onix.aspen3.serial_console.no_getty]
- [x] [serial] Add the opt-in swayidle lock and enable it on aspen3. r[onix.idle.lock] r[onix.aspen3.idle.lock]

## Phase 2: Deploy and verify

- [ ] [serial] Deploy aspen3 with `onix-deploy` and check the nftables ruleset and service reachability over loopback and the tailnet. r[onix.network.tailnet_only_services]
- [ ] [serial] Check that the masked getty is inactive and no longer logs. r[onix.aspen3.serial_console.no_getty]
- [ ] [serial] Check the rendered swayidle command and lock the session through `loginctl lock-session`. r[onix.aspen3.idle.lock]
- [ ] [serial] Check that the rendered probe skips `nvidia-smi` on aspen3 and still reports a host with an NVIDIA GPU. r[onix.kiln_fleet.pressure_probe.gpu_presence]
