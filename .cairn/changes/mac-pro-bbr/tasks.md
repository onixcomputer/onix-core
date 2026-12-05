# Tasks

## 1. Select BBR

- [x] [serial] Load `tcp_bbr` and set the default congestion control to `bbr`. r[onix.britton-mac-pro.bbr]
  - `boot.kernelModules = [ "tcp_bbr" ]` and `net.ipv4.tcp_congestion_control = "bbr"`; validate and all three Cairn gates pass.

## 2. Deploy and re-measure

- [x] [serial] Deploy through Clan, confirm `bbr` is active, and repeat the bound download test. r[onix.britton-mac-pro.bbr]
  - Generation 188 activated; `sysctl net.ipv4.tcp_congestion_control` reads `bbr`. Three bound downloads on `enu1u4`: 21.6 / 38.3 / 37.7 MB/s, against the cubic 30.9 / 19.5 MB/s baseline — the upper band is higher and repeats.
