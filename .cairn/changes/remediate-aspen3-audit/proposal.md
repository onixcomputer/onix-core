## Why

A read-only audit of aspen3 on 2026-12-11 found:

- Loki (3100, `auth_enabled = false`), Prometheus (9090), node-exporter (9100), systemd-exporter (9558), Grafana (3000) and the Lemonade OpenAI-compatible API (13305) open on every interface. The clan service modules put these ports in `networking.firewall.allowedTCPPorts`, which applies to the LAN and to any Wi-Fi network the tablet joins.
- The kernel logged `NVRM: No NVIDIA GPU found.` 17,014 times, two lines every 15 s. britton-desktop's Kiln fleet coordinator runs a pressure probe on aspen3 that calls `nvidia-smi` whenever the binary exists. aspen3 carries the NVIDIA driver for a hot-plugged USB4 RTX 5080, which is usually absent.
- `serial-getty@ttyS0` restarted 11,392 times with `/dev/ttyS0: not a tty`: the kernel command line names a ttyS0 console and the GZ302 has no UART.
- Together these restart loops and kernel lines filled the 500 MB journal cap, so the journal held about 38 hours of a 10-day uptime.
- The swayidle service never locks the session. Noctalia v5 already locks before sleep through its logind delay inhibitor, so only idle locking is missing on a tablet that travels.

## What Changes

- Grafana, Loki, Prometheus, Prometheus exporters and the Lemonade API open their ports only on the Tailscale interface. Lemonade's llama.cpp RPC worker port is unchanged: it binds the selected cluster network.
- The Kiln fleet pressure probe calls `nvidia-smi` only when the target has an NVIDIA PCI function.
- aspen3 masks `serial-getty@ttyS0`.
- A new Home Manager option, `onix.idle.lock.enable` (default false), makes swayidle lock the Noctalia session at the `lock` idle timeout and on `loginctl lock-session`. aspen3 enables it.

## Impact

The firewall change is module-wide. Every host that runs these services stops accepting them on LAN interfaces when it is next deployed; tailnet clients are unaffected because `tailscale0` is a trusted interface and is now also named explicitly. Prometheus discovers its targets through Tailscale and Rex reaches Lemonade by its tailnet name, so no known client uses the LAN path.

The probe change takes effect on aspen3 once the coordinator host that probes it (britton-desktop) runs the new generation. Hosts with an NVIDIA GPU, including the DGX Sparks, still report GPU utilisation.

Disk encryption, Secure Boot and backups are out of scope.
