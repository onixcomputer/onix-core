## Measurement

`curl` of a 50 MB Cloudflare download bound to each interface, two runs per controller, on generation 187 (linux-asahi 7.3.7):

| Controller | Interface | Run 1 | Run 2 |
|---|---|---|---|
| cubic | `enu1u4` (default route) | 30.9 MB/s | 19.5 MB/s |
| bbr | `enu1u4` | 36.7 MB/s | 37.3 MB/s |
| cubic | `wld0` (backup) | 25.1 MB/s | 28.9 MB/s |
| bbr | `wld0` | 28.4 MB/s | 21.7 MB/s |

The cabled default route gained throughput and became consistent; the Wi-Fi backup was inconclusive, so the change is justified by the default route alone.

## Shape

`boot.kernelModules = [ "tcp_bbr" ]` plus `boot.kernel.sysctl."net.ipv4.tcp_congestion_control" = "bbr"` in the Mac Pro host module. `fq_codel` stays the default qdisc; no `sysctl` for it is added.

## Risk and rollback

BBR can be unfair to loss-based flows sharing a bottleneck; this host's bottleneck is a private uplink shared with the household, and BBR is the default on many current systems. Reverting is one sysctl and the module load; no reboot is needed to return to `cubic`.
