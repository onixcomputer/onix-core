## Why

The Mac Pro reaches the network only through a USB 2.0 1GbE adapter (the onboard 10GbE ports have no carrier). With the default `cubic` congestion control that path measured 19.5–30.9 MB/s and swung widely between runs; `bbr` on the same path measured 36.7–37.3 MB/s in both runs.

## What changes

Load `tcp_bbr` and make it the default congestion control on the Mac Pro. The queueing discipline stays `fq_codel`, the routes, metrics, and Tailscale configuration do not change.
