## Context

- `modules/tailscale/mk-nixos-config.nix` already lists `tailscale0` in `networking.firewall.trustedInterfaces`, so tailnet peers reach every port regardless of `allowedTCPPorts`. The global allow lists only add LAN and Wi-Fi exposure.
- Prometheus uses `discoveryMethod = "tailscale"`. Grafana and Loki are scraped and queried on loopback. mesh-llm calls Lemonade on `127.0.0.1:13305`, and Rex calls `aspen3-1.bison-tailor.ts.net:13305`.
- The coordinator's probe (`pressureProbeAsAgents` in `modules/kiln-fleet/coordinator.nix`) sends a shell script to each agent host over SSH every 15 s. Its GPU section ran `nvidia-smi` whenever the command existed.
- aspen3's `hardware.nvidia` configuration is deliberate: the open module binds a hot-plugged USB4 RTX 5080 when it is attached.
- Noctalia 5.4.1 ignores the v4-era `general.lockOnSuspend` key. Its v5 default `lockscreen.lock_before_suspend = true` holds a logind `sleep` delay inhibitor ("Lock before sleep"), and `noctalia msg session lock` locks the session.

## Decisions

1. Use `networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts` in the five service roles instead of an aspen3 override. The modules are the source of the exposure on every host that runs them, and `lib.mkForce` on aspen3's global list would silently drop ports other modules add.
2. Keep Lemonade's `clusterRpcPort` in the global list. RPC workers bind the selected cluster-network address, which need not be the tailnet.
3. Test for an NVIDIA device with `grep -qsx 0x10de /sys/bus/pci/devices/*/vendor` before calling `nvidia-smi`. Reading sysfs does not touch the driver. On 2026-12-11 the test was false on aspen3, aspen2 and britton-desktop, and true on spark-e442 (seven NVIDIA functions).
4. Keep the NVIDIA driver on aspen3 for the eGPU.
5. Mask the unit with `systemd.services."serial-getty@ttyS0".enable = false` rather than editing the kernel command line. The mask applies on switch, and switch-to-configuration stops a running unit whose new unit file is `/dev/null`. A command-line change would wait for a reboot.
6. Lock through the existing swayidle chain rather than Noctalia's own idle behaviours, so one idle manager owns the timeline. Lock at `timeouts.lock`, before DPMS off, and also on logind's `Lock` signal. Suspend locking stays with Noctalia's inhibitor.

## Verification

- Format the changed Nix files with the repository's treefmt configuration.
- Build aspen3's system closure from the published revision with `onix-deploy aspen3`, then switch through it.
- On aspen3 after the switch:
  - the generated nftables ruleset accepts 3000, 3100, 9090, 9100, 9558 and 13305 only on `tailscale0`;
  - `serial-getty@ttyS0` is masked and inactive, and agetty stops logging;
  - the swayidle command line contains the lock timeout and the `lock` handler;
  - the services still answer on loopback and on the tailnet address.
- Render the probe script and check that it skips `nvidia-smi` on aspen3 and still reports GPUs on a host with an NVIDIA device.
